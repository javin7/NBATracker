Add-Type -AssemblyName System.Web

$script:ProjectRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$script:PublicRoot = [System.IO.Path]::GetFullPath((Join-Path $script:ProjectRoot "public"))
$script:Cache = @{}

function Write-Log {
  param([string]$Message)

  $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
  Write-Host "[$timestamp] $Message"
}

function Get-StatusText {
  param([int]$StatusCode)

  switch ($StatusCode) {
    200 { "OK" }
    400 { "Bad Request" }
    403 { "Forbidden" }
    404 { "Not Found" }
    405 { "Method Not Allowed" }
    500 { "Internal Server Error" }
    default { "OK" }
  }
}

function Send-Response {
  param(
    [System.IO.Stream]$Stream,
    [int]$StatusCode,
    [byte[]]$Body,
    [string]$ContentType
  )

  if (-not $Body) {
    $Body = [byte[]]::new(0)
  }

  $headers = @(
    "HTTP/1.1 $StatusCode $(Get-StatusText -StatusCode $StatusCode)",
    "Content-Type: $ContentType",
    "Content-Length: $($Body.Length)",
    "Connection: close",
    ""
  ) -join "`r`n"

  $headerBytes = [System.Text.Encoding]::ASCII.GetBytes("$headers`r`n")
  $Stream.Write($headerBytes, 0, $headerBytes.Length)

  if ($Body.Length -gt 0) {
    $Stream.Write($Body, 0, $Body.Length)
  }

  $Stream.Flush()
}

function Send-JsonResponse {
  param(
    [System.IO.Stream]$Stream,
    [int]$StatusCode,
    $Body
  )

  $json = $Body | ConvertTo-Json -Depth 12
  $buffer = [System.Text.Encoding]::UTF8.GetBytes($json)
  Send-Response -Stream $Stream -StatusCode $StatusCode -Body $buffer -ContentType "application/json; charset=utf-8"
}

function Send-TextResponse {
  param(
    [System.IO.Stream]$Stream,
    [int]$StatusCode,
    [string]$Content,
    [string]$ContentType = "text/plain; charset=utf-8"
  )

  $buffer = [System.Text.Encoding]::UTF8.GetBytes($Content)
  Send-Response -Stream $Stream -StatusCode $StatusCode -Body $buffer -ContentType $ContentType
}

function Get-QueryValue {
  param(
    $Request,
    [string]$Name
  )

  $query = [System.Web.HttpUtility]::ParseQueryString($Request.Uri.Query)
  return $query.Get($Name)
}

function Get-MimeType {
  param([string]$Extension)

  switch ($Extension.ToLowerInvariant()) {
    ".html" { "text/html; charset=utf-8" }
    ".css" { "text/css; charset=utf-8" }
    ".js" { "application/javascript; charset=utf-8" }
    ".json" { "application/json; charset=utf-8" }
    ".svg" { "image/svg+xml" }
    ".png" { "image/png" }
    default { "application/octet-stream" }
  }
}

function Send-FileResponse {
  param(
    $Request,
    [System.IO.Stream]$Stream
  )

  $relativePath = [System.Uri]::UnescapeDataString($Request.Uri.AbsolutePath.TrimStart("/"))
  if ([string]::IsNullOrWhiteSpace($relativePath)) {
    $relativePath = "index.html"
  }

  $candidatePath = Join-Path $script:PublicRoot ($relativePath -replace "/", "\")
  $fullPath = [System.IO.Path]::GetFullPath($candidatePath)

  if (-not $fullPath.StartsWith($script:PublicRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
    Send-TextResponse -Stream $Stream -StatusCode 403 -Content "Forbidden"
    return
  }

  if (-not (Test-Path -LiteralPath $fullPath -PathType Leaf)) {
    Send-TextResponse -Stream $Stream -StatusCode 404 -Content "Not found"
    return
  }

  $bytes = [System.IO.File]::ReadAllBytes($fullPath)
  Send-Response -Stream $Stream -StatusCode 200 -Body $bytes -ContentType (Get-MimeType ([System.IO.Path]::GetExtension($fullPath)))
}

function Invoke-EspnRequest {
  param([string]$Uri)

  $headers = @{
    "User-Agent" = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/133.0 Safari/537.36"
    "Accept" = "application/json"
  }

  return Invoke-RestMethod -Uri $Uri -Headers $headers -Method Get -TimeoutSec 20
}

function Format-EspnDate {
  param([string]$DateString)

  return $DateString.Replace("-", "")
}

function Get-Team {
  param(
    $Competition,
    [string]$HomeAway
  )

  return $Competition.competitors | Where-Object { $_.homeAway -eq $HomeAway } | Select-Object -First 1
}

function Get-RecordSummary {
  param($Team)

  $summary = $null

  if ($Team.record -and $Team.record.summary) {
    $summary = $Team.record.summary
  }

  if (-not $summary -and $Team.records) {
    $summary = ($Team.records | ForEach-Object { $_.summary } | Where-Object { $_ } | Select-Object -First 1)
  }

  return $summary
}

function Get-CacheEntry {
  param([string]$Key)

  if ($script:Cache.ContainsKey($Key)) {
    $entry = $script:Cache[$Key]
    if ($entry.ExpiresAt -gt (Get-Date)) {
      return $entry.Value
    }

    $script:Cache.Remove($Key) | Out-Null
  }

  return $null
}

function Set-CacheEntry {
  param(
    [string]$Key,
    $Value,
    [int]$Seconds = 180
  )

  $script:Cache[$Key] = @{
    Value = $Value
    ExpiresAt = (Get-Date).AddSeconds($Seconds)
  }
}

function Get-SummaryData {
  param([string]$GameId)

  $cacheKey = "summary:$GameId"
  $cached = Get-CacheEntry -Key $cacheKey
  if ($null -ne $cached) {
    return $cached
  }

  $summaryUri = "https://site.api.espn.com/apis/site/v2/sports/basketball/nba/summary?event=$GameId"

  try {
    $summary = Invoke-EspnRequest -Uri $summaryUri
    Set-CacheEntry -Key $cacheKey -Value $summary -Seconds 300
    return $summary
  } catch {
    Write-Log ("Summary request failed for game {0}: {1}" -f $GameId, $_.Exception.Message)
    return $null
  }
}

function Get-StatisticDisplayValue {
  param(
    $Statistics,
    [string]$Key
  )

  $stat = $Statistics | Where-Object { $_.name -eq $Key } | Select-Object -First 1
  if ($stat) {
    return $stat.displayValue
  }

  return $null
}

function Convert-StatLine {
  param(
    $Keys,
    $Labels,
    $Values
  )

  $statLine = @()

  for ($i = 0; $i -lt $Keys.Count; $i++) {
    $value = $null
    if ($Values -and $i -lt $Values.Count) {
      $value = $Values[$i]
    }

    $statLine += [pscustomobject]@{
      key = $Keys[$i]
      label = $Labels[$i]
      value = $value
    }
  }

  return $statLine
}

function Convert-PlayerSection {
  param($TeamSection)

  $statisticsSection = $TeamSection.statistics | Select-Object -First 1
  if (-not $statisticsSection) {
    return $null
  }

  $keys = @($statisticsSection.keys)
  $labels = @($statisticsSection.labels)
  $athletes = @()

  foreach ($athleteEntry in @($statisticsSection.athletes)) {
    $position = $null
    if ($athleteEntry.athlete.position) {
      $position = $athleteEntry.athlete.position.abbreviation
    }

    $headshot = $null
    if ($athleteEntry.athlete.headshot) {
      $headshot = $athleteEntry.athlete.headshot.href
    }

    $athletes += [pscustomobject]@{
      id = $athleteEntry.athlete.id
      displayName = $athleteEntry.athlete.displayName
      shortName = $athleteEntry.athlete.shortName
      jersey = $athleteEntry.athlete.jersey
      position = $position
      headshot = $headshot
      starter = [bool]$athleteEntry.starter
      active = [bool]$athleteEntry.active
      didNotPlay = [bool]$athleteEntry.didNotPlay
      reason = $athleteEntry.reason
      ejected = [bool]$athleteEntry.ejected
      stats = Convert-StatLine -Keys $keys -Labels $labels -Values @($athleteEntry.stats)
    }
  }

  return [pscustomobject]@{
    title = $statisticsSection.name
    labels = $labels
    keys = $keys
    totals = Convert-StatLine -Keys $keys -Labels $labels -Values @($statisticsSection.totals)
    athletes = $athletes
  }
}

function Convert-BoxscoreTeam {
  param(
    $TeamInfo,
    $PlayerSection
  )

  $summaryStats = @()
  foreach ($stat in @($TeamInfo.statistics)) {
    $summaryStats += [pscustomobject]@{
      key = $stat.name
      label = $stat.abbreviation
      description = $stat.label
      value = $stat.displayValue
    }
  }

  $teamColor = "#ffffff"
  if ($TeamInfo.team.color) {
    $teamColor = "#$($TeamInfo.team.color)"
  }

  return [pscustomobject]@{
    id = $TeamInfo.team.id
    displayName = $TeamInfo.team.displayName
    abbreviation = $TeamInfo.team.abbreviation
    shortDisplayName = $TeamInfo.team.shortDisplayName
    logo = $TeamInfo.team.logo
    color = $teamColor
    homeAway = $TeamInfo.homeAway
    snapshot = $summaryStats
    playerSection = $PlayerSection
  }
}

function Get-GameDetail {
  param([string]$GameId)

  $cacheKey = "game-detail:$GameId"
  $cached = Get-CacheEntry -Key $cacheKey
  if ($null -ne $cached) {
    return $cached
  }

  $summary = Get-SummaryData -GameId $GameId
  if (-not $summary) {
    throw "Unable to load game detail."
  }

  $headerCompetition = $summary.header.competitions | Select-Object -First 1
  $headerHome = Get-Team -Competition $headerCompetition -HomeAway "home"
  $headerAway = Get-Team -Competition $headerCompetition -HomeAway "away"
  $boxscoreTeams = @($summary.boxscore.teams)
  $boxscorePlayers = @($summary.boxscore.players)
  $teams = @()

  for ($i = 0; $i -lt $boxscoreTeams.Count; $i++) {
    $playerSection = $null
    if ($i -lt $boxscorePlayers.Count) {
      $playerSection = Convert-PlayerSection -TeamSection $boxscorePlayers[$i]
    }

    $teams += Convert-BoxscoreTeam -TeamInfo $boxscoreTeams[$i] -PlayerSection $playerSection
  }

  $boxscoreAvailable = $false
  if ($teams) {
    foreach ($team in $teams) {
      if ($team.playerSection -and $team.playerSection.athletes.Count -gt 0) {
        $boxscoreAvailable = $true
      }
    }
  }

  $payload = [pscustomobject]@{
    gameId = $GameId
    title = "$($headerAway.team.abbreviation) @ $($headerHome.team.abbreviation)"
    startTime = $headerCompetition.date
    status = [pscustomobject]@{
      name = if ($headerCompetition.status.type.description) { $headerCompetition.status.type.description } else { $headerCompetition.status.type.name }
      detail = $headerCompetition.status.type.detail
      shortDetail = $headerCompetition.status.type.shortDetail
      state = $headerCompetition.status.type.state
    }
    venue = if ($summary.gameInfo -and $summary.gameInfo.venue) { $summary.gameInfo.venue.fullName } else { $null }
    attendance = if ($summary.gameInfo) { $summary.gameInfo.attendance } else { $null }
    boxscoreAvailable = $boxscoreAvailable
    note = if ($boxscoreAvailable) { $null } else { "Player box scores will appear once the game has started." }
    matchup = [pscustomobject]@{
      home = [pscustomobject]@{
        id = $headerHome.team.id
        displayName = $headerHome.team.displayName
        abbreviation = $headerHome.team.abbreviation
        score = $headerHome.score
      }
      away = [pscustomobject]@{
        id = $headerAway.team.id
        displayName = $headerAway.team.displayName
        abbreviation = $headerAway.team.abbreviation
        score = $headerAway.score
      }
    }
    teams = $teams
  }

  Set-CacheEntry -Key $cacheKey -Value $payload -Seconds 120
  return $payload
}

function Get-OddsFromSources {
  param(
    $Competition,
    $Summary,
    $HomeTeam,
    $AwayTeam
  )

  $scoreboardOdds = $null
  $pickcenter = $null

  if ($Competition.odds) {
    $scoreboardOdds = $Competition.odds | Select-Object -First 1
  }

  if ($Summary -and $Summary.pickcenter) {
    $pickcenter = $Summary.pickcenter | Select-Object -First 1
  }

  $homeMoneyline = $null
  $awayMoneyline = $null

  if ($pickcenter -and $pickcenter.homeTeamOdds) {
    $homeMoneyline = $pickcenter.homeTeamOdds.moneyLine
  }

  if ($pickcenter -and $pickcenter.awayTeamOdds) {
    $awayMoneyline = $pickcenter.awayTeamOdds.moneyLine
  }

  $provider = $null
  if ($pickcenter -and $pickcenter.provider) {
    $provider = $pickcenter.provider.name
  } elseif ($scoreboardOdds -and $scoreboardOdds.provider) {
    $provider = $scoreboardOdds.provider.name
  }

  $details = $null
  if ($pickcenter -and $pickcenter.details) {
    $details = $pickcenter.details
  } elseif ($scoreboardOdds -and $scoreboardOdds.details) {
    $details = $scoreboardOdds.details
  }

  $spread = $null
  if ($pickcenter -and $pickcenter.spread -ne $null) {
    $spread = $pickcenter.spread
  } elseif ($scoreboardOdds -and $scoreboardOdds.spread -ne $null) {
    $spread = $scoreboardOdds.spread
  }

  $overUnder = $null
  if ($pickcenter -and $pickcenter.overUnder -ne $null) {
    $overUnder = $pickcenter.overUnder
  } elseif ($scoreboardOdds -and $scoreboardOdds.overUnder -ne $null) {
    $overUnder = $scoreboardOdds.overUnder
  }

  $available = $details -or
    ($spread -ne $null) -or
    ($overUnder -ne $null) -or
    ($homeMoneyline -ne $null) -or
    ($awayMoneyline -ne $null)

  return [pscustomobject]@{
    available = [bool]$available
    provider = $provider
    details = $details
    spread = $spread
    overUnder = $overUnder
    homeMoneyline = $homeMoneyline
    awayMoneyline = $awayMoneyline
    homeTeam = $HomeTeam.team.shortDisplayName
    awayTeam = $AwayTeam.team.shortDisplayName
  }
}

function Convert-Game {
  param($Event)

  $competition = $Event.competitions | Select-Object -First 1
  $homeTeam = Get-Team -Competition $competition -HomeAway "home"
  $awayTeam = Get-Team -Competition $competition -HomeAway "away"
  $summary = Get-SummaryData -GameId $Event.id
  $odds = Get-OddsFromSources -Competition $competition -Summary $summary -HomeTeam $homeTeam -AwayTeam $awayTeam

  return [pscustomobject]@{
    id = $Event.id
    name = $Event.name
    shortName = $Event.shortName
    startTime = $Event.date
    status = [pscustomobject]@{
      name = if ($Event.status.type.description) { $Event.status.type.description } else { $Event.status.type.name }
      detail = $Event.status.type.detail
      shortDetail = $Event.status.type.shortDetail
      state = $Event.status.type.state
    }
    home = [pscustomobject]@{
      id = $homeTeam.team.id
      displayName = $homeTeam.team.displayName
      abbreviation = $homeTeam.team.abbreviation
      logo = $homeTeam.team.logo
      score = $homeTeam.score
      record = Get-RecordSummary -Team $homeTeam
    }
    away = [pscustomobject]@{
      id = $awayTeam.team.id
      displayName = $awayTeam.team.displayName
      abbreviation = $awayTeam.team.abbreviation
      logo = $awayTeam.team.logo
      score = $awayTeam.score
      record = Get-RecordSummary -Team $awayTeam
    }
    odds = $odds
  }
}

function Get-GamesForDate {
  param([string]$DateString)

  $cacheKey = "games:$DateString"
  $cached = Get-CacheEntry -Key $cacheKey
  if ($null -ne $cached) {
    return $cached
  }

  $scoreboardUri = "https://site.api.espn.com/apis/site/v2/sports/basketball/nba/scoreboard?limit=1000&dates=$(Format-EspnDate -DateString $DateString)"
  $scoreboard = Invoke-EspnRequest -Uri $scoreboardUri

  $games = @()
  foreach ($event in ($scoreboard.events | Sort-Object date)) {
    $games += Convert-Game -Event $event
  }

  $payload = [pscustomobject]@{
    requestedDate = $DateString
    games = $games
  }

  Set-CacheEntry -Key $cacheKey -Value $payload -Seconds 120
  return $payload
}

function Handle-ApiGames {
  param(
    $Request,
    [System.IO.Stream]$Stream
  )

  $date = Get-QueryValue -Request $Request -Name "date"
  if ([string]::IsNullOrWhiteSpace($date)) {
    $date = Get-Date -Format "yyyy-MM-dd"
  }

  if ($date -notmatch '^\d{4}-\d{2}-\d{2}$') {
    Send-JsonResponse -Stream $Stream -StatusCode 400 -Body @{
      error = "Use a date in YYYY-MM-DD format."
    }
    return
  }

  try {
    $payload = Get-GamesForDate -DateString $date
    Send-JsonResponse -Stream $Stream -StatusCode 200 -Body $payload
  } catch {
    Write-Log "Games request failed: $($_.Exception.Message)"
    Send-JsonResponse -Stream $Stream -StatusCode 500 -Body @{
      error = "Unable to load NBA games right now."
    }
  }
}

function Handle-ApiGameDetail {
  param(
    $Request,
    [System.IO.Stream]$Stream
  )

  $gameId = Get-QueryValue -Request $Request -Name "gameId"
  if ([string]::IsNullOrWhiteSpace($gameId)) {
    Send-JsonResponse -Stream $Stream -StatusCode 400 -Body @{
      error = "Use a gameId query parameter."
    }
    return
  }

  try {
    $payload = Get-GameDetail -GameId $gameId
    Send-JsonResponse -Stream $Stream -StatusCode 200 -Body $payload
  } catch {
    Write-Log "Game detail request failed: $($_.Exception.Message)"
    Send-JsonResponse -Stream $Stream -StatusCode 500 -Body @{
      error = "Unable to load box score details right now."
    }
  }
}

function Handle-Request {
  param(
    $Request,
    [System.IO.Stream]$Stream
  )

  $path = $Request.Uri.AbsolutePath

  if ($path -eq "/api/games") {
    Handle-ApiGames -Request $Request -Stream $Stream
    return
  }

  if ($path -eq "/api/game") {
    Handle-ApiGameDetail -Request $Request -Stream $Stream
    return
  }

  Send-FileResponse -Request $Request -Stream $Stream
}

$listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 8080)
$listener.Start()

Write-Log "NBA Tracker is running at http://localhost:8080/"
Write-Log "Press Ctrl+C to stop the server."

try {
  while ($true) {
    $client = $listener.AcceptTcpClient()

    try {
      $stream = $client.GetStream()
      $reader = [System.IO.StreamReader]::new($stream, [System.Text.Encoding]::ASCII, $false, 1024, $true)
      $requestLine = $reader.ReadLine()

      if ([string]::IsNullOrWhiteSpace($requestLine)) {
        continue
      }

      $parts = $requestLine.Split(" ")
      $method = $parts[0]
      $target = if ($parts.Length -ge 2) { $parts[1] } else { "/" }
      $headers = @{}

      while ($true) {
        $line = $reader.ReadLine()
        if ($null -eq $line -or $line -eq "") {
          break
        }

        $separatorIndex = $line.IndexOf(":")
        if ($separatorIndex -gt 0) {
          $headerName = $line.Substring(0, $separatorIndex)
          $headerValue = $line.Substring($separatorIndex + 1).Trim()
          $headers[$headerName] = $headerValue
        }
      }

      if ($method -ne "GET") {
        Send-TextResponse -Stream $stream -StatusCode 405 -Content "Only GET requests are supported."
        continue
      }

      $request = [pscustomobject]@{
        Method = $method
        Uri = [System.Uri]"http://localhost:8080$target"
        Headers = $headers
      }

      Handle-Request -Request $request -Stream $stream
    } catch {
      Write-Log "Request handling failed: $($_.Exception.Message)"
      try {
        Send-TextResponse -Stream $stream -StatusCode 500 -Content "Internal server error."
      } catch {
      }
    } finally {
      if ($reader) {
        $reader.Dispose()
      }

      if ($stream) {
        $stream.Dispose()
      }

      $client.Close()
    }
  }
} finally {
  $listener.Stop()
}
