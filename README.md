Slack Emoji Leaderboard
=======================

Who has uploaded the most emoji's to slack this week? Now you can finally know!

> [!NOTE]
> Slack now binds browser sessions to the device using Chrome's
> [Device Bound Session Credentials (DBSC)](https://developer.chrome.com/docs/web-platform/device-bound-session-credentials).
> Sending only the `d` cookie gets an HTTP `403` with a
> `secure-session-challenge` header. The script now sends the browser's
> entire `Cookie` header instead, which includes the short-lived bound
> cookies. Because those expire within minutes, copy fresh values right
> before any run that needs to talk to Slack (see Setup below).

## Requirements

Ruby 3.3.6

For some reason, it seemed to fail in Ruby 3.1.6, and I didn't bother trying to figure out
why or what other versions it fails at, so for a guaranteed working experience, just use
3.3.6

## Setup

We use environment variables to access the tokens and cookies needed to query
Slack's API. Copy the sample file over to a `.env` file:

```
cp env.sample .env
```

And fill in the values with the appropriate token and cookie header that you get from
Slack. This is a bit hacky because I wanted to avoid having to make a specific API
key or Slack App or Robot, so I just get these values from the Chrome inspector when
browsing Slack's emoji page.  Use the following steps to get them yourself:

1) In Slack, go to the main Slack menu -> Customize Workplace
2) On the given page, open up developer tools and look at the
   network requests. Specifically inspect the `adminList` request.
3) From there, grab the `token` value from the request body and the
   entire `Cookie` request header (under "Request Headers").
4) Set those values in your `.env` file as `SLACK_PARAM_TOKEN` and
   `SLACK_COOKIE_HEADER`, along with your workspace domain as `SLACK_DOMAIN`
   (e.g. `mycompany.slack.com`). Wrap the cookie in single quotes so `$` or `"`
   characters in it aren't interpreted.
5) Run the script soon after: part of the cookie expires within minutes,
   so if you start getting `403` errors, copy fresh values and try again.
   Emoji data is cached per day in `cache/YYYY-MM-DD/`, so later runs on the
   same day only need fresh values if you use `--cache-bust` or `--post`.
6) Optional: set `SLACK_NO_CHANNEL_INVITE` to a comma-separated list of the
   Slack emails of people who should never be invited to the channel by
   `--post`. They're still @-mentioned in the leaderboard.

Then make sure to bundle install and you're ready to go!

```
bundle install
```

## Run

```
./main.rb --help
Usage: ./main.rb [--weeks 1 --top 5]
        --days NUM                   How many days ago to check for emoji uploads. Defaults to all time.
        --weeks NUM                  How many weeks ago to check for emoji uploads. Defaults to all time.
        --years NUM                  How many years ago to check for emoji uploads. Defaults to all time.
        --since DATE                 YYYY-MM-DD Emoji uploads since the given date starting at 12am. Default to all time.
        --top NUM                    Show the top NUM uploaders, defaults to displaying all.
        --cache-bust                 Skip the cache even if it exists and query Slack.
        --post [TARGET]              After printing, ask to post to Slack. TARGET defaults to #emojis. Use #channel or @user (DM).
```

Example run:

```
./main.rb --weeks 5 --top 3
Reading emojis from cache...

Showing the top 3 emoji uploaders since 2024-11-15 15:42:40 -0800:

1) @Sangoro: 7
2) @Luffytaro: 4
3) @Zorojuro: 3

:99: :chill-guy: :copy_that: :done2: :makessense: :outofoffice: :stressed: :bufo-offers-a-report-in-these-trying-times: :bufo-offers-perrot: :bufo-offers-reports: :lucas-lobster: :frankie-dog: :george-dog: :nala-dog: 
```
