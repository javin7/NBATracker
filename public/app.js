const elements = {
  datePicker: document.getElementById("date-picker"),
  previousDay: document.getElementById("previous-day"),
  nextDay: document.getElementById("next-day"),
  todayButton: document.getElementById("today-button"),
  retryButton: document.getElementById("retry-button"),
  selectedDateLabel: document.getElementById("selected-date-label"),
  gamesMeta: document.getElementById("games-meta"),
  gamesPanel: document.getElementById("games-panel"),
  loadingState: document.getElementById("loading-state"),
  errorState: document.getElementById("error-state"),
  errorMessage: document.getElementById("error-message"),
  emptyState: document.getElementById("empty-state"),
  gamesGrid: document.getElementById("games-grid"),
  detailOverlay: document.getElementById("detail-overlay"),
  detailLoading: document.getElementById("detail-loading"),
  detailError: document.getElementById("detail-error"),
  detailErrorMessage: document.getElementById("detail-error-message"),
  detailEmpty: document.getElementById("detail-empty"),
  detailEmptyMessage: document.getElementById("detail-empty-message"),
  detailContent: document.getElementById("detail-content"),
  detailTitle: document.getElementById("detail-title"),
  detailMeta: document.getElementById("detail-meta"),
  closeDetail: document.getElementById("close-detail")
};

const state = {
  selectedDate: todayDateString(),
  selectedGameId: null,
  gamesRefreshTimer: null,
  detailRefreshTimer: null
};

const GAMES_REFRESH_MS = 30000;
const DETAIL_REFRESH_MS = 10000;

function todayDateString() {
  return new Date().toLocaleDateString("en-CA");
}

function setSelectedDate(dateString) {
  state.selectedDate = dateString;
  elements.datePicker.value = dateString;
  elements.selectedDateLabel.textContent = formatHeadingDate(dateString);
}

function formatHeadingDate(dateString) {
  const date = new Date(`${dateString}T12:00:00`);
  const today = todayDateString();
  const label = new Intl.DateTimeFormat("en-US", {
    weekday: "long",
    month: "long",
    day: "numeric"
  }).format(date);

  return dateString === today ? `${label} - Today` : label;
}

function formatLongDateTime(value) {
  if (!value) {
    return "";
  }

  return new Intl.DateTimeFormat("en-US", {
    weekday: "short",
    month: "short",
    day: "numeric",
    hour: "numeric",
    minute: "2-digit"
  }).format(new Date(value));
}

function shiftDate(dateString, days) {
  const date = new Date(`${dateString}T12:00:00`);
  date.setDate(date.getDate() + days);
  return date.toLocaleDateString("en-CA");
}

function showState(view) {
  const viewMap = {
    loading: elements.loadingState,
    error: elements.errorState,
    empty: elements.emptyState,
    games: elements.gamesGrid
  };

  Object.values(viewMap).forEach((node) => node.classList.add("hidden"));
  elements.gamesPanel.setAttribute("aria-busy", view === "loading" ? "true" : "false");
  viewMap[view].classList.remove("hidden");
}

function showDetailState(view) {
  const viewMap = {
    loading: elements.detailLoading,
    error: elements.detailError,
    empty: elements.detailEmpty,
    content: elements.detailContent
  };

  Object.values(viewMap).forEach((node) => node.classList.add("hidden"));
  viewMap[view].classList.remove("hidden");
}

function formatTime(game) {
  if (game.status.state === "post" || game.status.state === "in") {
    return game.status.shortDetail || game.status.detail || "In progress";
  }

  if (!game.startTime) {
    return "Time TBD";
  }

  return new Intl.DateTimeFormat("en-US", {
    hour: "numeric",
    minute: "2-digit"
  }).format(new Date(game.startTime));
}

function statusClass(statusState) {
  return statusState === "in" ? "status-pill live" : "status-pill";
}

function renderOdds(odds) {
  if (!odds || !odds.available) {
    return `
      <div class="odds-panel">
        <div class="odds-line">
          <p class="odds-title">Odds</p>
          <span class="odds-provider">Unavailable</span>
        </div>
        <p class="odds-detail">No posted line</p>
      </div>
    `;
  }

  const detail =
    odds.details ||
    (odds.spread !== null && odds.spread !== undefined ? `Spread ${odds.spread}` : "Line posted");
  const overUnder = odds.overUnder ? `${odds.overUnder}` : "-";
  const awayMoneyline = odds.awayMoneyline ?? "N/A";
  const homeMoneyline = odds.homeMoneyline ?? "N/A";
  const provider = odds.provider || "ESPN";

  return `
    <div class="odds-panel">
      <div class="odds-line">
        <p class="odds-title">Odds</p>
        <span class="odds-provider">${provider}</span>
      </div>
      <p class="odds-detail">${detail}</p>
      <div class="odds-chip-row">
        <div class="odds-chip">
          <span>O/U</span>
          <strong>${overUnder}</strong>
        </div>
        <div class="odds-chip">
          <span>${odds.awayTeam || "Away"}</span>
          <strong>${formatMoneyline(awayMoneyline)}</strong>
        </div>
        <div class="odds-chip">
          <span>${odds.homeTeam || "Home"}</span>
          <strong>${formatMoneyline(homeMoneyline)}</strong>
        </div>
      </div>
    </div>
  `;
}

function formatMoneyline(value) {
  if (value === "N/A") {
    return value;
  }

  const numericValue = Number(value);
  if (Number.isNaN(numericValue)) {
    return value;
  }

  return numericValue > 0 ? `+${numericValue}` : `${numericValue}`;
}

function renderGameCard(game) {
  return `
    <button type="button" class="game-card" data-game-id="${game.id}" aria-label="Open ${game.name} box score">
      <div class="card-topline">
        <span class="game-time">${formatTime(game)}</span>
        <span class="${statusClass(game.status.state)}">${game.status.name}</span>
      </div>
      <div class="team-stack">
        ${renderTeamRow(game.away, game.status.state)}
        ${renderTeamRow(game.home, game.status.state)}
      </div>
      ${renderOdds(game.odds)}
      <div class="card-footer">
        <span>Click for player box score</span>
        <span class="card-arrow">View</span>
      </div>
    </button>
  `;
}

function renderTeamRow(team, gameState) {
  const score =
    gameState === "pre" || team.score === null || team.score === undefined || team.score === ""
      ? "-"
      : team.score;

  return `
    <div class="team-row">
      <div class="team-main">
        <img class="team-logo" src="${team.logo}" alt="${team.displayName} logo" loading="lazy">
        <div>
          <div class="team-name">
            <span>${team.displayName}</span>
            <span class="team-abbrev">${team.abbreviation}</span>
          </div>
          <div class="team-meta">${team.record || "Record unavailable"}</div>
        </div>
      </div>
      <div class="team-score">${score}</div>
    </div>
  `;
}

async function loadGames(options = {}) {
  const { silent = false } = options;

  if (!silent) {
    showState("loading");
    elements.gamesMeta.textContent = "Loading games...";
  }

  try {
    const response = await fetch(`/api/games?date=${state.selectedDate}`);
    if (!response.ok) {
      throw new Error("Unable to load games right now.");
    }

    const data = await response.json();
    const games = Array.isArray(data.games) ? data.games : [];

    elements.gamesMeta.textContent =
      games.length === 0
        ? "No games scheduled"
        : `${games.length} game${games.length === 1 ? "" : "s"} on the board`;

    if (games.length === 0) {
      elements.gamesGrid.innerHTML = "";
      showState("empty");
      return;
    }

    elements.gamesGrid.innerHTML = games.map(renderGameCard).join("");
    showState("games");
  } catch (error) {
    if (silent) {
      return;
    }

    elements.errorMessage.textContent = error.message || "Something went wrong while loading games.";
    elements.gamesMeta.textContent = "Unable to load games";
    showState("error");
  }
}

function openDetailOverlay() {
  elements.detailOverlay.classList.remove("hidden");
  document.body.classList.add("detail-open");
}

function closeDetailOverlay() {
  stopDetailRefresh();
  elements.detailOverlay.classList.add("hidden");
  document.body.classList.remove("detail-open");
  state.selectedGameId = null;
}

function renderSnapshotStats(team) {
  const stats = Array.isArray(team.snapshot) ? team.snapshot.slice(0, 6) : [];
  if (stats.length === 0) {
    return "";
  }

  return `
    <div class="snapshot-grid">
      ${stats
        .map(
          (stat) => `
            <div class="snapshot-card">
              <span>${stat.label || stat.description}</span>
              <strong>${stat.value}</strong>
            </div>
          `
        )
        .join("")}
    </div>
  `;
}

function renderTotalStats(playerSection) {
  if (!playerSection || !Array.isArray(playerSection.totals) || playerSection.totals.length === 0) {
    return "";
  }

  return `
    <div class="totals-row">
      ${playerSection.totals
        .slice(0, 8)
        .map(
          (stat) => `
            <div class="total-chip">
              <span>${stat.label}</span>
              <strong>${stat.value || "-"}</strong>
            </div>
          `
        )
        .join("")}
    </div>
  `;
}

function renderPlayerStatRow(stats) {
  return stats
    .slice(0, 8)
    .map(
      (stat) => `
        <div class="player-stat">
          <span>${stat.label}</span>
          <strong>${stat.value || "-"}</strong>
        </div>
      `
    )
    .join("");
}

function renderPlayerCard(player) {
  const availabilityLabel = player.didNotPlay ? player.reason || "Did not play" : player.starter ? "Starter" : "Bench";
  const headshot = player.headshot || "https://a.espncdn.com/i/headshots/nba/players/full/1966.png";

  return `
    <article class="player-card ${player.didNotPlay ? "inactive-player" : ""}">
      <div class="player-summary">
        <div class="player-header">
          <img class="player-headshot" src="${headshot}" alt="${player.displayName}" loading="lazy">
          <div>
            <h4>${player.displayName}</h4>
            <p>${[player.position, player.jersey ? `#${player.jersey}` : null].filter(Boolean).join(" | ") || "Roster"}</p>
          </div>
        </div>
        <div class="player-availability">${availabilityLabel}</div>
      </div>
      <div class="player-stats-grid">
        ${renderPlayerStatRow(player.stats || [])}
      </div>
    </article>
  `;
}

function renderPlayerGroup(title, players) {
  if (!players.length) {
    return "";
  }

  return `
    <section class="player-group">
      <div class="player-group-header">
        <h4>${title}</h4>
        <span>${players.length}</span>
      </div>
      <div class="players-grid">
        ${players.map(renderPlayerCard).join("")}
      </div>
    </section>
  `;
}

function renderTeamBoxscore(team, gameState) {
  const playerSection = team.playerSection;
  const players = playerSection && Array.isArray(playerSection.athletes) ? playerSection.athletes : [];
  const onCourtPlayers = players.filter((player) => player.active && !player.didNotPlay);
  const offCourtPlayers = players.filter((player) => !player.active && !player.didNotPlay);
  const unavailablePlayers = players.filter((player) => player.didNotPlay);
  const shouldSplitByCourt = gameState === "in" && (onCourtPlayers.length > 0 || offCourtPlayers.length > 0);

  let playersMarkup = "";
  if (players.length > 0) {
    if (shouldSplitByCourt) {
      playersMarkup = `
        ${renderPlayerGroup("On Court", onCourtPlayers)}
        ${renderPlayerGroup("Off Court", offCourtPlayers)}
        ${renderPlayerGroup("Unavailable", unavailablePlayers)}
      `;
    } else {
      playersMarkup = `
        ${renderPlayerGroup("Players", offCourtPlayers.length > 0 ? offCourtPlayers : players.filter((player) => !player.didNotPlay))}
        ${renderPlayerGroup("Unavailable", unavailablePlayers)}
      `;
    }
  }

  return `
    <section class="boxscore-team">
      <div class="boxscore-team-header">
        <div class="boxscore-team-brand">
          <img class="boxscore-team-logo" src="${team.logo}" alt="${team.displayName} logo" loading="lazy">
          <div>
            <h3>${team.displayName}</h3>
            <p>${team.homeAway === "home" ? "Home" : "Away"}</p>
          </div>
        </div>
        <span class="team-badge" style="--team-accent:${team.color};">${team.abbreviation}</span>
      </div>
      ${renderTotalStats(playerSection)}
      ${playersMarkup}
      ${players.length === 0 ? renderSnapshotStats(team) : ""}
    </section>
  `;
}

function renderDetail(detail) {
  const venueBits = [formatLongDateTime(detail.startTime), detail.venue].filter(Boolean);
  elements.detailTitle.textContent = detail.title || "Game detail";
  elements.detailMeta.textContent = venueBits.join(" | ");
  const noteMarkup = detail.boxscoreAvailable
    ? ""
    : `<div class="detail-note">${detail.note || "No player box score is available yet."}</div>`;

  elements.detailContent.innerHTML = `
    <div class="detail-scoreboard">
      <div class="detail-score-team">
        <span>${detail.matchup.away.abbreviation}</span>
        <strong>${detail.matchup.away.score || "-"}</strong>
      </div>
      <div class="detail-score-center">
        <p>${detail.status.name}</p>
        <strong>${detail.status.shortDetail || detail.status.detail || ""}</strong>
      </div>
      <div class="detail-score-team">
        <span>${detail.matchup.home.abbreviation}</span>
        <strong>${detail.matchup.home.score || "-"}</strong>
      </div>
    </div>
    ${noteMarkup}
    <div class="boxscore-grid">
      ${detail.teams.map((team) => renderTeamBoxscore(team, detail.status.state)).join("")}
    </div>
  `;
  showDetailState("content");
}

async function loadGameDetail(gameId, options = {}) {
  const { silent = false } = options;

  if (!silent) {
    elements.detailContent.innerHTML = "";
    elements.detailTitle.textContent = "Box score";
    elements.detailMeta.textContent = "";
    showDetailState("loading");
  }

  try {
    const response = await fetch(`/api/game?gameId=${encodeURIComponent(gameId)}`);
    if (!response.ok) {
      throw new Error("Unable to load the box score right now.");
    }

    const detail = await response.json();
    if (state.selectedGameId !== gameId) {
      return;
    }

    renderDetail(detail);
  } catch (error) {
    if (silent) {
      return;
    }

    elements.detailErrorMessage.textContent = error.message || "Unable to load the box score right now.";
    showDetailState("error");
  }
}

async function openGameDetail(gameId) {
  state.selectedGameId = gameId;
  openDetailOverlay();
  await loadGameDetail(gameId);
  startDetailRefresh();
}

function startGamesRefresh() {
  stopGamesRefresh();
  state.gamesRefreshTimer = window.setInterval(() => {
    if (document.visibilityState !== "visible") {
      return;
    }

    loadGames({ silent: true });
  }, GAMES_REFRESH_MS);
}

function stopGamesRefresh() {
  if (state.gamesRefreshTimer) {
    window.clearInterval(state.gamesRefreshTimer);
    state.gamesRefreshTimer = null;
  }
}

function startDetailRefresh() {
  stopDetailRefresh();
  state.detailRefreshTimer = window.setInterval(() => {
    if (!state.selectedGameId || document.visibilityState !== "visible") {
      return;
    }

    loadGameDetail(state.selectedGameId, { silent: true });
    loadGames({ silent: true });
  }, DETAIL_REFRESH_MS);
}

function stopDetailRefresh() {
  if (state.detailRefreshTimer) {
    window.clearInterval(state.detailRefreshTimer);
    state.detailRefreshTimer = null;
  }
}

function bindEvents() {
  elements.datePicker.addEventListener("change", () => {
    if (!elements.datePicker.value) {
      return;
    }

    setSelectedDate(elements.datePicker.value);
    loadGames();
  });

  elements.previousDay.addEventListener("click", () => {
    setSelectedDate(shiftDate(state.selectedDate, -1));
    loadGames();
  });

  elements.nextDay.addEventListener("click", () => {
    setSelectedDate(shiftDate(state.selectedDate, 1));
    loadGames();
  });

  elements.todayButton.addEventListener("click", () => {
    setSelectedDate(todayDateString());
    loadGames();
  });

  elements.retryButton.addEventListener("click", loadGames);

  elements.gamesGrid.addEventListener("click", (event) => {
    const card = event.target.closest("[data-game-id]");
    if (!card) {
      return;
    }

    openGameDetail(card.dataset.gameId);
  });

  elements.closeDetail.addEventListener("click", closeDetailOverlay);

  elements.detailOverlay.addEventListener("click", (event) => {
    if (event.target === elements.detailOverlay) {
      closeDetailOverlay();
    }
  });

  document.addEventListener("keydown", (event) => {
    if (event.key === "Escape" && !elements.detailOverlay.classList.contains("hidden")) {
      closeDetailOverlay();
    }
  });

  document.addEventListener("visibilitychange", () => {
    if (document.visibilityState !== "visible") {
      return;
    }

    loadGames({ silent: true });
    if (state.selectedGameId) {
      loadGameDetail(state.selectedGameId, { silent: true });
    }
  });
}

function init() {
  setSelectedDate(state.selectedDate);
  bindEvents();
  loadGames();
  startGamesRefresh();
}

init();
