# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

This is a Ruby script that generates a leaderboard of Slack emoji uploaders by scraping Slack's internal API. The application authenticates using browser session tokens and cookies obtained via developer tools, avoiding the need for official Slack API keys.

## Architecture

- **Single-file application**: All functionality is contained in `main.rb`
- **Data flow**: Slack API → Local cache → Leaderboard generation
- **Authentication**: Uses browser session tokens (`SLACK_PARAM_TOKEN`) and cookies (`SLACK_COOKIE_D`)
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
```

### Ruby version management
The project requires Ruby 3.3.6 (specified in `.tool-versions`). Use a Ruby version manager like `rbenv` or `asdf` to ensure compatibility.

## Key Implementation Details

### Authentication Setup
Users must manually extract authentication tokens from browser developer tools:
1. Navigate to Slack → Customize Workplace
2. Open developer tools, find `adminList` network request
3. Extract `token` from request body and `d` cookie value
4. Set `SLACK_DOMAIN`, `SLACK_PARAM_TOKEN`, and `SLACK_COOKIE_D` in `.env`

### API Endpoints Used
- `api/emoji.adminList`: Paginated emoji data with uploader information
- `api/users.list`: User ID to display name mapping (legacy, now redundant)

### Data Processing
- Filters out emoji aliases to avoid double-counting
- Groups emojis by uploader display name
- Supports time-based filtering and top-N results
- Displays both leaderboard and uploaded emoji names

## Environment Variables
- `SLACK_DOMAIN`: Your Slack workspace domain (e.g., "mycompany.slack.com")
- `SLACK_PARAM_TOKEN`: Session token from browser (starts with "xoxc-")
- `SLACK_COOKIE_D`: Session cookie from browser (starts with "xoxd-")