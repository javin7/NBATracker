# NBA Tracker

A lightweight local web app that shows NBA games for today by default and lets you move backward or forward to any date. Each game card includes the matchup time, team info, live score when available, and ESPN odds data when it is published.

Click any game to open a dark-mode detail view with player box scores, ESPN headshots, and pregame team snapshots when the box score is not live yet.

## Run it

1. Open PowerShell in `C:\Users\javin\Downloads\NBA Tracker`
2. Run:

```powershell
powershell -ExecutionPolicy Bypass -File .\server.ps1
```

3. Open [http://localhost:8080](http://localhost:8080)

## Notes

- Schedule data comes from ESPN's public NBA scoreboard endpoint.
- Odds, team snapshots, and player box scores come from ESPN's public NBA summary endpoint and may be unavailable for some completed or far-future games.
