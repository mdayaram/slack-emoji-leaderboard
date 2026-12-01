# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

This is a Ruby script that generates a leaderboard of Slack emoji uploaders by scraping Slack's internal API. The application authenticates using browser session tokens and cookies obtained via developer tools, avoiding the need for official Slack API keys.

## Architecture

- **Single-file application**: All functionality is contained in `main.rb`
- **Data flow**: Slack API → Local cache → Leaderboard generation
- **Authentication**: Uses browser session tokens (`SLACK_PARAM_TOKEN`) and the full browser Cookie header (`SLACK_COOKIE_HEADER`)
- **Caching system**: Daily cache files stored in `cache/YYYY-MM-DD/` to avoid repeated API calls
- **Rate limiting**: Built-in delays and retry logic for 429 responses

## Development Commands

### Setup
```bash
# Install dependencies
bundle install

# Copy environment template
cp env.sample .env
# Then edit .env with your Slack tokens
```

### Running the application
```bash
# Show help
./main.rb --help

# Basic usage - all time leaderboard
./main.rb

# Recent activity
./main.rb --weeks 2 --top 10
./main.rb --days 7 --top 5
./main.rb --since 2024-01-01

# Force refresh cache
./main.rb --cache-bust

# Post the leaderboard to Slack (defaults to #emojis; also #channel or @user)
./main.rb --weeks 2 --top 10 --post
```

### Ruby version management
The project requires Ruby 3.3.6 (specified in `.tool-versions`). Use a Ruby version manager like `rbenv` or `asdf` to ensure compatibility.

## Key Implementation Details

### Authentication Setup
Users must manually extract authentication tokens from browser developer tools:
1. Navigate to Slack → Customize Workplace
2. Open developer tools, find `adminList` network request
3. Extract `token` from request body and the entire `Cookie` request header
4. Set `SLACK_DOMAIN`, `SLACK_PARAM_TOKEN`, and `SLACK_COOKIE_HEADER` in `.env`

Slack uses Device Bound Session Credentials (DBSC): the `d` cookie alone gets a 403 with a `secure-session-challenge` header. The full Cookie header includes the short-lived bound cookies, so it must be sent verbatim and refreshed shortly before any run that hits the Slack API (cache miss, `--cache-bust`, or `--post`).

### API Endpoints Used
- `api/emoji.adminList`: Paginated emoji data with uploader information
- `api/users.list`: Resolves `@user` targets for `--post` (also used by the legacy, now-redundant user ID map)
- `api/conversations.list`, `api/conversations.open`: Resolve `#channel` and DM targets for `--post`
- `api/conversations.members`, `api/conversations.invite`: Invite leaderboard members not in the target channel
- `api/users.lookupByEmail`: Resolve `SLACK_NO_CHANNEL_INVITE` emails to user IDs (only when someone would be invited; cached daily in `email_user_ids.json`, and any error other than `users_not_found` aborts the post)
- `api/chat.postMessage`: Post the leaderboard, splitting long messages into threaded continuations

### Data Processing
- Filters out emoji aliases to avoid double-counting
- Groups emojis by uploader display name
- Supports time-based filtering and top-N results
- Displays both leaderboard and uploaded emoji names
- Optionally posts the result to Slack with `--post`

## Environment Variables
- `SLACK_DOMAIN`: Your Slack workspace domain (e.g., "mycompany.slack.com")
- `SLACK_PARAM_TOKEN`: Session token from browser (starts with "xoxc-")
- `SLACK_COOKIE_HEADER`: Entire `Cookie` request header from the browser (includes `d=xoxd-...`)
- `SLACK_NO_CHANNEL_INVITE` (optional): Comma-separated emails of users who are never invited to the target channel by `--post` (they are still @-mentioned)
