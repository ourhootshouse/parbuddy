// Server-side mirror of the iOS side-game rules, used only to detect big
// moments (skin won, press, match closed out) for push notifications.

export interface GHole {
  number: number;
  par: number;
  strokeIndex: number;
}

export interface GPlayer {
  id: string;
  userId?: string | null;
  name: string;
  teeId?: string;
  handicap: number;
  team?: number;
  scores: Record<string, number>;
}

export interface GPress {
  id?: string;
  segment: "front" | "back" | "overall";
  startHole: number;
  pairIndex?: number;
}

export interface GGame {
  id: string;
  kind: "skins" | "nassau" | "stableford" | "matchPlay";
  useNet?: boolean;
  skinsCarryovers?: boolean;
  nassauAutoPress?: boolean;
  nassauPresses?: GPress[];
  matchFormat?: "singles" | "bestBall";
  sideA?: string[];
  sideB?: string[];
}

export interface GState {
  holeOrder: number[];
  holes: GHole[];
  players: GPlayer[];
  games: GGame[];
}

export interface Moment {
  key: string;
  kind: "skin_won" | "press" | "match_closed";
  hole: number | null;
  text: string;
}

export function strokesReceived(handicap: number, strokeIndex: number, holeCount: number): number {
  if (holeCount <= 0 || strokeIndex < 1) return 0;
  if (handicap >= 0) {
    const base = Math.floor(handicap / holeCount);
    const extra = handicap % holeCount;
    return base + (strokeIndex <= extra ? 1 : 0);
  }
  const owed = -handicap;
  const base = Math.floor(owed / holeCount);
  const extra = owed % holeCount;
  const back = base + (strokeIndex > holeCount - extra ? 1 : 0);
  return back === 0 ? 0 : -back;
}

interface Ctx {
  state: GState;
  order: number[];
  ranks: Map<number, number>;
  holeCount: number;
}

function makeCtx(state: GState): Ctx {
  const order = state.holeOrder;
  const played = new Set(order);
  const subset = state.holes
    .filter((h) => played.has(h.number))
    .sort((a, b) => (a.strokeIndex !== b.strokeIndex ? a.strokeIndex - b.strokeIndex : a.number - b.number));
  const ranks = new Map<number, number>();
  subset.forEach((h, i) => ranks.set(h.number, i + 1));
  return { state, order, ranks, holeCount: Math.max(1, order.length) };
}

function hcp(p: GPlayer): number {
  return Math.round(p.handicap || 0);
}

function scaled(v: number, ctx: Ctx): number {
  return ctx.holeCount <= 9 ? Math.round(v / 2) : v;
}

function score(p: GPlayer, hole: number): number | undefined {
  const v = p.scores?.[String(hole)];
  return typeof v === "number" ? v : undefined;
}

interface Side {
  players: GPlayer[];
  name: string;
}

function side(players: GPlayer[]): Side {
  return { players, name: players.map((p) => p.name).join(" & ") };
}

function findPlayers(state: GState, ids: string[] | undefined): GPlayer[] {
  return (ids ?? []).map((id) => state.players.find((p) => p.id.toLowerCase() === id.toLowerCase())).filter((p): p is GPlayer => !!p);
}

function matchSides(game: GGame, state: GState): [Side, Side] | null {
  const players = state.players;
  let a = findPlayers(state, game.sideA);
  let b = findPlayers(state, game.sideB);
  if (game.matchFormat === "bestBall") {
    if (!a.length || !b.length) {
      const t0 = players.filter((p) => (p.team ?? 0) === 0);
      const t1 = players.filter((p) => (p.team ?? 0) === 1);
      if (t0.length === 2 && t1.length === 2) {
        a = t0;
        b = t1;
      } else if (players.length === 4) {
        a = [players[0], players[2]];
        b = [players[1], players[3]];
      } else return null;
    }
    if (a.length !== 2 || b.length !== 2) return null;
  } else {
    if (!a.length || !b.length) {
      if (players.length < 2) return null;
      a = [players[0]];
      b = [players[1]];
    }
    if (a.length !== 1 || b.length !== 1) return null;
  }
  const aIds = new Set(a.map((p) => p.id));
  if (b.some((p) => aIds.has(p.id))) return null;
  return [side(a), side(b)];
}

function lowest(sides: Side[]): number {
  return Math.min(...sides.flatMap((s) => s.players.map(hcp)));
}

function sideScore(s: Side, hole: number, useNet: boolean, low: number, ctx: Ctx): number | undefined {
  const vals: number[] = [];
  for (const p of s.players) {
    const g = score(p, hole);
    if (g === undefined) continue;
    if (!useNet) {
      vals.push(g);
    } else {
      const diff = scaled(hcp(p), ctx) - scaled(low, ctx);
      vals.push(g - strokesReceived(diff, ctx.ranks.get(hole) ?? hole, ctx.holeCount));
    }
  }
  return vals.length ? Math.min(...vals) : undefined;
}

function outcome(a: Side, b: Side, hole: number, useNet: boolean, low: number, ctx: Ctx): number | undefined {
  const sa = sideScore(a, hole, useNet, low, ctx);
  const sb = sideScore(b, hole, useNet, low, ctx);
  if (sa === undefined || sb === undefined) return undefined;
  return sa < sb ? 1 : sb < sa ? -1 : 0;
}

interface MatchRun {
  closedHole: number | null;
  closedText: string | null;
  presses: { hole: number; text: string }[];
  thruHole: number | null;
}

function runMatch(
  a: Side,
  b: Side,
  holes: number[],
  useNet: boolean,
  low: number,
  ctx: Ctx,
  autoPress: boolean,
  label: string,
): MatchRun {
  let lead = 0;
  let played = 0;
  let closed = false;
  const run: MatchRun = { closedHole: null, closedText: null, presses: [], thruHole: null };
  let pressedAtTwoDown = false;
  for (let i = 0; i < holes.length; i++) {
    const hole = holes[i];
    const o = outcome(a, b, hole, useNet, low, ctx);
    if (o === undefined) break;
    played += 1;
    lead += o;
    run.thruHole = hole;
    const remaining = holes.length - played;
    if (autoPress && Math.abs(lead) >= 2 && !pressedAtTwoDown && i + 1 < holes.length && !(Math.abs(lead) > remaining)) {
      pressedAtTwoDown = true;
      const down = lead > 0 ? b.name : a.name;
      run.presses.push({ hole, text: `${label}: ${down} pressed (2 down after ${hole})` });
    } else if (Math.abs(lead) < 2) {
      pressedAtTwoDown = false;
    }
    if (!closed && Math.abs(lead) > remaining) {
      closed = true;
      const winner = lead > 0 ? a.name : b.name;
      run.closedHole = hole;
      run.closedText =
        remaining > 0
          ? `${label}: ${winner} wins ${Math.abs(lead)} & ${remaining}`
          : `${label}: ${winner} wins ${Math.abs(lead)} up`;
    }
  }
  if (!closed && played === holes.length && holes.length > 0) {
    run.closedHole = holes[holes.length - 1];
    if (lead === 0) run.closedText = `${label}: halved`;
    else run.closedText = `${label}: ${lead > 0 ? a.name : b.name} wins ${Math.abs(lead)} up`;
  }
  return run;
}

function segments(order: number[]): { seg: "front" | "back" | "overall"; holes: number[] }[] {
  const front = order.filter((h) => h <= 9);
  const back = order.filter((h) => h >= 10);
  if (!front.length || !back.length) return [{ seg: "overall", holes: order }];
  return [
    { seg: "front", holes: front },
    { seg: "back", holes: back },
    { seg: "overall", holes: order },
  ];
}

function nassauPairs(game: GGame, state: GState): [Side, Side][] {
  const players = state.players;
  if (game.matchFormat === "bestBall" && players.length === 4) {
    const s = matchSides(game, state);
    if (s) return [s];
  }
  if (players.length === 2) return [[side([players[0]]), side([players[1]])]];
  const pairs: [Side, Side][] = [];
  for (let i = 0; i < players.length; i++) {
    for (let j = i + 1; j < players.length; j++) pairs.push([side([players[i]]), side([players[j]])]);
  }
  return pairs;
}

const segTitle = { front: "Front", back: "Back", overall: "Overall" } as const;

export function detectMoments(state: GState): Moment[] {
  const ctx = makeCtx(state);
  const moments: Moment[] = [];
  for (const game of state.games ?? []) {
    if (game.kind === "skins") {
      const players = state.players;
      let carry = 0;
      for (const hole of ctx.order) {
        if (players.length < 2) break;
        const vals: { p: GPlayer; v: number }[] = [];
        for (const p of players) {
          const g = score(p, hole);
          if (g === undefined) break;
          const net = game.useNet
            ? g - strokesReceived(scaled(hcp(p), ctx), ctx.ranks.get(hole) ?? hole, ctx.holeCount)
            : g;
          vals.push({ p, v: net });
        }
        if (vals.length !== players.length) break;
        const lowScore = Math.min(...vals.map((x) => x.v));
        const winners = vals.filter((x) => x.v === lowScore);
        if (winners.length === 1) {
          const skins = carry + 1;
          const name = winners[0].p.name;
          moments.push({
            key: `${game.id}:skin:${hole}`,
            kind: "skin_won",
            hole,
            text: skins > 1 ? `${name} won ${skins} skins on hole ${hole}` : `${name} won the skin on hole ${hole}`,
          });
          carry = 0;
        } else if (game.skinsCarryovers !== false) {
          carry += 1;
        }
      }
    } else if (game.kind === "matchPlay") {
      const s = matchSides(game, state);
      if (!s) continue;
      const [a, b] = s;
      const run = runMatch(a, b, ctx.order, game.useNet !== false, lowest([a, b]), ctx, false, "Match");
      if (run.closedText) {
        moments.push({ key: `${game.id}:closed`, kind: "match_closed", hole: run.closedHole, text: run.closedText });
      }
    } else if (game.kind === "nassau") {
      const pairs = nassauPairs(game, state);
      pairs.forEach(([a, b], pairIndex) => {
        const low = lowest([a, b]);
        const multi = pairs.length > 1;
        for (const { seg, holes } of segments(ctx.order)) {
          const label = `${multi ? `${a.name} v ${b.name} ` : ""}${segTitle[seg]}`;
          type Bet = { holes: number[]; tag: string };
          const bets: Bet[] = [{ holes, tag: "main" }];
          for (const press of game.nassauPresses ?? []) {
            if (press.segment === seg && (press.pairIndex ?? 0) === pairIndex) {
              const idx = holes.indexOf(press.startHole);
              if (idx >= 0) {
                bets.push({ holes: holes.slice(idx), tag: `manual:${press.startHole}` });
                moments.push({
                  key: `${game.id}:press:${pairIndex}:${seg}:manual:${press.startHole}`,
                  kind: "press",
                  hole: press.startHole,
                  text: `${label}: press from hole ${press.startHole}`,
                });
              }
            }
          }
          for (let bi = 0; bi < bets.length; bi++) {
            const bet = bets[bi];
            const run = runMatch(a, b, bet.holes, game.useNet !== false, low, ctx, game.nassauAutoPress === true, label);
            for (const p of run.presses) {
              const idx = bet.holes.indexOf(p.hole);
              const next = bet.holes[idx + 1];
              bets.push({ holes: bet.holes.slice(idx + 1), tag: `auto:${next}` });
              moments.push({
                key: `${game.id}:press:${pairIndex}:${seg}:auto:${next}`,
                kind: "press",
                hole: next,
                text: p.text,
              });
            }
            if (run.closedText) {
              moments.push({
                key: `${game.id}:closed:${pairIndex}:${seg}:${bet.tag}`,
                kind: "match_closed",
                hole: run.closedHole,
                text: run.closedText,
              });
            }
          }
        }
      });
    }
  }
  return moments;
}
