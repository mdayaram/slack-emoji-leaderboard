#!/usr/bin/env ruby

require "rubygems"
require "bundler/setup"

require "time"
require "date"
require "httpx"
require "json"
require "dotenv/load"
require "progressbar"
require "optparse"

def slack_param_token
  ENV["SLACK_PARAM_TOKEN"]
end

def slack_cookie_header
  ENV["SLACK_COOKIE_HEADER"]
end

def slack_domain
  "https://#{ENV["SLACK_DOMAIN"]}"
end

# Users listed here (by email, since handles can change) are never invited to
# the target channel when posting, even if they're not in it. They are still
# @-mentioned in the leaderboard.
def no_invite_emails
  ENV["SLACK_NO_CHANNEL_INVITE"].to_s.split(/[\s,]+/).reject(&:empty?).map(&:downcase).uniq
end

def verify_env!
  if slack_param_token.to_s.empty? || slack_cookie_header.to_s.empty?
    raise "Please set SLACK_PARAM_TOKEN and SLACK_COOKIE_HEADER for slack auth."
  end
end

# Slack's sessions are bound to the browser (Device Bound Session
# Credentials), so the `d` cookie alone gets a 403. Send the browser's
# entire Cookie header verbatim, which includes the short-lived bound
# cookies alongside `d`.
def slack_http
  HTTPX.with(headers: { "cookie" => slack_cookie_header.strip })
end

def cache_dir
  @cache_dir ||= Pathname.new(File.join(__dir__, "cache", DateTime.now.strftime("%Y-%m-%d")))
end

def pbar!(title, total = nil)
  ProgressBar.create(title: title, total: total) 
end

def log(msg)
  puts msg
end

# We probably don't need this anymore since emojis contains display name.
def get_user_id_map(from_cache: true)
  cache_file = cache_dir.join("user_id_map.json")

  if from_cache && cache_file.exist?
    log("Reading user id map from cache...")
    users = JSON.parse(cache_file.read)
    return users
  end

  url = File.join(slack_domain, "api/users.list")
  params = {
    token: slack_param_token,
    limit: 100,
  }
  
  http = slack_http

  query_bar = pbar!("Fetching user info from Slack")
  members = []
  loop do
    query_bar.increment

    response = http.post(url, form: params)
    raise "request failed! #{response.error}: #{response.body.to_s}" if response.error
    
    parsed = JSON.parse(response.body.to_s)
    raise "Response was not OK! #{parsed}" if !parsed["ok"]

    members += parsed["members"]
    
    next_cursor = parsed["response_metadata"]["next_cursor"].to_s
    break if next_cursor.empty?
      
    params = params.merge({ cursor: next_cursor })
    sleep(0.1) # Avoid hitting the rate limit
  end
  query_bar.finish

  map_bar = pbar!("Parsing user data", members.size)
  user_map = {}
  members.each do |u|
    map_bar.increment
    next if u["deleted"]

    slack_name = u["profile"]["display_name"].to_s
    slack_name = u["profile"]["real_name"].to_s if slack_name.empty?

    user_map[u["id"]] = slack_name
  end

  log("Writing user data to cache...")
  cache_dir.mkpath
  cache_file.open("w") { |f| f.write(JSON.pretty_generate(user_map)) }

  user_map
end

def get_emojis(from_cache: true)
  cache_file = cache_dir.join("emojis.json")

  if from_cache && cache_file.exist?
    log("Reading emojis from cache...")
    emojis = JSON.parse(cache_file.read)
    return emojis
  end

  url = File.join(slack_domain, "api/emoji.adminList")
  params = {
    token: slack_param_token,
    page: 1,
    count: 100,
    sort_by: "name",
    sort_dir: "asc",
  }

  http = slack_http

  emojis_bar = pbar!("Fetching emojis from slack")

  response = http.post(url, form: params)
  raise "request failed! #{response.error}" if response.error

  response_body = JSON.parse(response.body.to_s)
  raise "Ok not true! #{response_body}" if !response_body["ok"]
  
  emojis = response_body["emoji"]

  total_expected = response_body["paging"]["total"]
  total_pages = response_body["paging"]["pages"]

  emojis_bar.total = total_expected
  emojis.size.times { emojis_bar.increment }

  (2..total_pages).each do |page|
    params[:page] = page
    response = nil

    loop do
      response = http.post(url, form: params)
      if response.error && response.status == 429
        sleep(1)
      else
        break
      end
    end

    raise "request failed! #{response.error}: #{response.body.to_s}" if response.error
    
    response_body = JSON.parse(response.body.to_s)
    raise "Ok not true! #{response_body}" if !response_body["ok"]

    emojis += response_body["emoji"]

    response_body["emoji"].size.times { emojis_bar.increment }
  end

  noalias_emojis = emojis.reject { |e| e["is_alias"] == 1 }

  log("Writing emoji data to cache...")
  cache_dir.mkpath
  cache_file.open("w") { |f| f.write(JSON.pretty_generate(noalias_emojis)) }

  return noalias_emojis
end

# Sample Emoji JSON:
# {
#   "name": "+++1",
#   "is_alias": 0,
#   "alias_for": "",
#   "url": "https://emoji.slack-edge.com/TBPR4B74Y/%252B%252B%252B1/165bb739875e5f96.png",
#   "team_id": "TBPR4B74Y",
#   "user_id": "U0383JGA16C",
#   "created": 1693516337,
#   "is_bad": false,
#   "user_display_name": "Ian Chesal",
#   "avatar_hash": "8a307b2a66ee",
#   "can_delete": false,
#   "synonyms": []
# }
def compute_leaderboard(emojis, top_num, since)
  emojis = emojis.select { |e| e["created"] >= since }
  by_person = emojis.group_by { |e| e["user_id"] }

  requested_top = top_num
  requested_top = nil if !requested_top.nil? && by_person.size < requested_top
  effective_top = requested_top || by_person.size

  count_by_person = by_person.map { |k, v| [k, v.size] }.sort_by { |a| -a.last }

  distinct_counts = count_by_person.map(&:last).uniq
  if effective_top < distinct_counts.size
    cutoff_count = distinct_counts[effective_top - 1]
    count_by_person = count_by_person.select { |a| a.last >= cutoff_count }
  end

  rows = []
  current_rank = 1
  previous_count = nil
  count_by_person.each do |user_id, count|
    current_rank += 1 if previous_count && count != previous_count
    display_name = by_person[user_id].first["user_display_name"]
    rows << { rank: current_rank, user_id: user_id, display_name: display_name, count: count }
    previous_count = count
  end

  top_emojis = count_by_person.flat_map { |uid, _| by_person[uid] }

  { rows: rows, top_emojis: top_emojis, requested_top: requested_top, since: since }
end

def format_leaderboard_rows(rows, style:)
  rows.map { |r|
    label = style == :slack ? "<@#{r[:user_id]}>" : "@#{r[:display_name]}"
    "#{r[:rank]}) #{label}: #{r[:count]}"
  }.join("\n")
end

def format_emoji_list(emojis)
  emojis.map { |e| ":#{e["name"]}:" }.join(" ")
end

def print_leaderboard(result)
  log("")
  label = result[:requested_top].nil? ? "all" : "the top #{result[:requested_top]}"
  log("Showing #{label} emoji uploaders since #{Time.at(result[:since])}:\n\n")
  log(format_leaderboard_rows(result[:rows], style: :handle))
  log("")
  log(format_emoji_list(result[:top_emojis]))
end

# Raised when Slack responds with ok: false. +error+ is Slack's error code
# (e.g. "users_not_found") so callers can handle specific failures.
class SlackApiError < StandardError
  attr_reader :error

  def initialize(endpoint, error)
    @error = error
    super("Slack API error (#{endpoint}): #{error}")
  end
end

def slack_post(endpoint, params = {})
  url = File.join(slack_domain, "api/#{endpoint}")
  params = { token: slack_param_token }.merge(params)
  http = slack_http

  response = http.post(url, form: params)
  raise "request failed! #{response.error}: #{response.body.to_s}" if response.error

  parsed = JSON.parse(response.body.to_s)
  raise SlackApiError.new(endpoint, parsed["error"] || parsed.inspect) unless parsed["ok"]
  parsed
end

def lookup_channel_id(name)
  cursor = nil
  loop do
    params = { limit: 200, types: "public_channel,private_channel" }
    params[:cursor] = cursor if cursor
    parsed = slack_post("conversations.list", params)
    parsed["channels"].each do |c|
      return c["id"] if c["name"] == name
    end
    cursor = parsed.dig("response_metadata", "next_cursor").to_s
    return nil if cursor.empty?
    sleep(0.1)
  end
end

def lookup_user_id(name)
  cursor = nil
  loop do
    params = { limit: 200 }
    params[:cursor] = cursor if cursor
    parsed = slack_post("users.list", params)
    parsed["members"].each do |m|
      next if m["deleted"]
      profile = m["profile"] || {}
      return m["id"] if m["name"] == name ||
                       profile["display_name"] == name ||
                       profile["display_name_normalized"] == name
    end
    cursor = parsed.dig("response_metadata", "next_cursor").to_s
    return nil if cursor.empty?
    sleep(0.1)
  end
end

# Resolves emails to Slack user IDs with users.lookupByEmail, caching results
# per day so each email is looked up at most once a day. Emails with no Slack
# user (e.g. a typo) are warned about and skipped; they aren't cached, so a
# corrected or newly created account is picked up on the next run.
#
# Any other failure raises. This list protects people from being invited, so a
# lookup that can't be trusted must abort the post rather than silently drop
# someone's protection.
def lookup_user_ids_by_email(emails, from_cache: true)
  cache_file = cache_dir.join("email_user_ids.json")
  id_by_email = from_cache && cache_file.exist? ? JSON.parse(cache_file.read) : {}

  missing = emails - id_by_email.keys
  missing.each do |email|
    begin
      id_by_email[email] = slack_post("users.lookupByEmail", email: email).dig("user", "id")
    rescue SlackApiError => e
      raise_lookup_failure(email, e) unless e.error == "users_not_found"
      log("Warning: no Slack user found for #{email} in SLACK_NO_CHANNEL_INVITE.")
    rescue => e
      raise_lookup_failure(email, e)
    end
    sleep(0.1)
  end

  if missing.any? { |email| id_by_email.key?(email) }
    cache_dir.mkpath
    cache_file.open("w") { |f| f.write(JSON.pretty_generate(id_by_email)) }
  end

  emails.filter_map { |email| id_by_email[email] }
end

def raise_lookup_failure(email, error)
  raise "Could not look up #{email} from SLACK_NO_CHANNEL_INVITE (#{error.message}). " \
        "Aborting before posting so nobody on that list is invited by mistake."
end

def open_dm(user_id)
  slack_post("conversations.open", users: user_id).dig("channel", "id")
end

def get_channel_members(channel_id)
  members = []
  cursor = nil
  loop do
    params = { channel: channel_id, limit: 200 }
    params[:cursor] = cursor if cursor
    parsed = slack_post("conversations.members", params)
    members.concat(parsed["members"] || [])
    cursor = parsed.dig("response_metadata", "next_cursor").to_s
    break if cursor.empty?
    sleep(0.1)
  end
  members
end

# Invites users to a channel one at a time so a single failure (e.g. a
# deactivated account that can no longer be invited) doesn't block the rest.
# Returns a list of [user_id, error_message] for any that could not be invited.
def invite_to_channel(channel_id, user_ids)
  failures = []
  user_ids.each do |uid|
    begin
      slack_post("conversations.invite", channel: channel_id, users: uid)
    rescue => e
      failures << [uid, e.message]
    end
    sleep(0.2)
  end
  failures
end

def resolve_post_target(target)
  target = "#emojis" if target.nil?

  if target.start_with?("#")
    name = target[1..]
    channel_id = lookup_channel_id(name)
    raise "Channel ##{name} not found." if channel_id.nil?
    { channel_id: channel_id, display: "##{name}", type: :channel }
  elsif target.start_with?("@")
    name = target[1..]
    user_id = lookup_user_id(name)
    raise "User @#{name} not found." if user_id.nil?
    { channel_id: open_dm(user_id), display: "@#{name} (DM)", type: :dm }
  else
    raise "Unknown --post target: #{target} (expected #channel or @user)"
  end
end

def confirm?(prompt)
  print prompt
  $stdout.flush
  answer = $stdin.gets.to_s.strip.downcase
  answer == "y" || answer == "yes"
end

def read_preamble
  print "Preamble (one line, enter to finish): "
  $stdout.flush
  content = $stdin.gets.to_s.strip
  content.empty? ? nil : content
end

# Slack silently splits any message longer than ~4000 characters into multiple
# messages, breaking at an arbitrary point (often mid-emoji). We split ourselves
# on whitespace/newline boundaries so tokens like :emoji: stay intact, keeping a
# safety margin under the limit.
SLACK_MESSAGE_LIMIT = 3900

# Splits text into chunks that each stay under +limit+ characters, breaking only
# on newline or space boundaries so no token (e.g. a space-separated :emoji:) is
# split apart.
def split_for_slack(text, limit: SLACK_MESSAGE_LIMIT)
  # Build a list of [separator_before, atom] pairs. A line is a single atom
  # unless it's over the limit, in which case it's broken into words.
  atoms = []
  text.split("\n", -1).each_with_index do |line, li|
    line_sep = li.zero? ? "" : "\n"
    if line.length <= limit
      atoms << [line_sep, line]
    else
      line.split(" ").each_with_index do |word, wi|
        atoms << [wi.zero? ? line_sep : " ", word]
      end
    end
  end

  chunks = []
  current = +""
  atoms.each do |sep, atom|
    if current.empty?
      current << atom
    elsif current.length + sep.length + atom.length <= limit
      current << sep << atom
    else
      chunks << current
      current = +atom # drop the leading separator when starting a fresh chunk
    end
  end
  chunks << current unless current.empty?
  chunks
end

# Posts text to Slack, splitting long messages into a first channel message plus
# continuation replies threaded under it.
def post_to_slack(channel_id, text)
  chunks = split_for_slack(text)
  first = slack_post("chat.postMessage", channel: channel_id, text: chunks.first)
  thread_ts = first["ts"]

  chunks.drop(1).each do |chunk|
    slack_post("chat.postMessage", channel: channel_id, text: chunk, thread_ts: thread_ts)
    sleep(0.5)
  end
end

def main!
  top_num = nil
  since = 0
  from_cache = true
  should_post = false
  post_target = nil

  OptionParser.new do |opt|
    opt.banner = "Usage: ./main.rb [--weeks 1 --top 5]"

    opt.on("--days NUM", "How many days ago to check for emoji uploads. Defaults to all time.") do |o|
      since = Time.now.to_i - o.to_i * 24 * 60 * 60
    end

    opt.on("--weeks NUM", "How many weeks ago to check for emoji uploads. Defaults to all time.") do |o|
      since = Time.now.to_i - o.to_i * 7 * 24 * 60 * 60
    end

    opt.on("--years NUM", "How many years ago to check for emoji uploads. Defaults to all time.") do |o|
      since = Time.now.to_i - o.to_i * 365 * 24 * 60 * 60
    end

    opt.on("--since DATE", "YYYY-MM-DD Emoji uploads since the given date starting at 12am. Default to all time.") do |o|
      since = Time.parse(o).to_i
    end

    opt.on("--top NUM", "Show the top NUM uploaders, defaults to displaying all.") do |o|
      top_num = o.to_i
    end

    opt.on("--cache-bust", "Skip the cache even if it exists and query Slack.") do |_|
      from_cache = false
    end

    opt.on("--post [TARGET]", "After printing, ask to post to Slack. TARGET defaults to #emojis. Use #channel or @user (DM).") do |o|
      should_post = true
      post_target = o
    end
  end.parse!

  all_emojis = get_emojis(from_cache: from_cache)
  result = compute_leaderboard(all_emojis, top_num, since)
  print_leaderboard(result)

  return unless should_post

  target = resolve_post_target(post_target)
  return unless confirm?("\nPost leaderboard to #{target[:display]}? (y/N) ")

  preamble = read_preamble
  if preamble.nil?
    log("Preamble was empty — aborting post.")
    return
  end

  body = format_leaderboard_rows(result[:rows], style: :slack)
  emojis_line = format_emoji_list(result[:top_emojis])
  message = "#{preamble}\n\n#{body}\n\n#{emojis_line}"

  # We mention everyone on the leaderboard. If any of them aren't in the target
  # channel, Slack shows a broken "invite them?" prompt on API-posted messages,
  # so offer to invite them ourselves before posting. People listed in
  # SLACK_NO_CHANNEL_INVITE are never invited.
  if target[:type] == :channel
    name_by_id = result[:rows].to_h { |r| [r[:user_id], r[:display_name]] }
    non_members = result[:rows].map { |r| r[:user_id] } - get_channel_members(target[:channel_id])
    # Only spend lookups when someone would actually be invited.
    skipped = non_members.empty? ? [] : non_members & lookup_user_ids_by_email(no_invite_emails, from_cache: from_cache)
    non_members -= skipped

    unless skipped.empty?
      log("\nNot inviting (listed in SLACK_NO_CHANNEL_INVITE):")
      skipped.each { |id| log("  - #{name_by_id[id] || id}") }
    end

    unless non_members.empty?
      log("\nThe following people are not currently in #{target[:display]}:")
      non_members.each { |id| log("  - #{name_by_id[id] || id}") }

      if confirm?("Invite them? (y/N) ")
        failures = invite_to_channel(target[:channel_id], non_members)
        invited = non_members.size - failures.size
        log("Invited #{invited} #{invited == 1 ? "person" : "people"} to #{target[:display]}.")
        unless failures.empty?
          log("Could not invite #{failures.size}:")
          failures.each { |id, err| log("  - #{name_by_id[id] || id}: #{err}") }
        end
      end
    end
  end

  post_to_slack(target[:channel_id], message)
  log("Posted to #{target[:display]}.")
end

main!
