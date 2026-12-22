// l10n-allow-file: made-up chat text for the Metal transcript's differential check, not shipped UI.
// The differential check's fixed chats (sim/metal/README.md): two made-up Codex chats in the shapes of the dogfood
// chat the Metal half broke on (a reply the person wrote into mid-sentence, the reply going on under the same
// message after the agent read it, then parallel shell calls whose commands are long heredocs, some failed, their
// output streamed), one still running and one cancelled; the committed shrunk failures; and the chat simulator's
// scenarios and recorded chats, each as records.
import { existsSync, readdirSync, readFileSync } from "node:fs";
import type { EventRecord } from "../../eventRecord";
import { SCENARIOS } from "../scenarios";
import { type Chat, type Step, records } from "./streams";

const STORY =
  "# The Keeper of Gull Point\n\nMara kept the lamp at Gull Point for nine winters. Every night she climbed the " +
  "ninety-one steps, wound the clockwork and trimmed the wick, and every morning she wrote one line in the log: " +
  "*wind from the west, two ships, all well.* On the tenth winter a boy rowed out through the sleet with a tin box " +
  "under his arm. \u201CMy grandfather said you would know what this opens,\u201D he said, and set it on the table " +
  "between them. Mara turned the box over. On its lid, scratched in a sailor\u2019s hand, was the lighthouse " +
  "itself, and under it a single word: *\u201CHave";
const AFTER = " you kept the light?\u201D*\n\nShe smiled, and took the brass key from the hook by the door.\n\nT";

const cutsOf = (text: string, every: number) => {
  const out: number[] = [];
  let at = 0;
  for (const point of text) {
    at += point.length;
    if (at % every === 0 && at < text.length) out.push(at);
  }
  return out;
};

const heredoc = (name: string, lines: number, wide: boolean) =>
  [`mkdir -p ~/Downloads/gull-point && cat > ~/Downloads/gull-point/${name} <<'EOF'`,
    ...Array.from({ length: lines }, (_, index) =>
      wide && index % 9 === 4
        ? `  const tile${index} = "${"#".repeat(160)}"; // row ${index} of the sea`
        : `  draw(ctx, ${index}, ${index % 7}); // wave ${index}`),
    "EOF", `wc -l ~/Downloads/gull-point/${name}`].join("\n");

const lines = (count: number, prefix: string) =>
  Array.from({ length: count }, (_, index) => `${prefix} ${index}: ok`).join("\n");

/** The dogfood shapes: `end` decides whether the turn is still running (no turn result) or was stopped. */
function steeredHeredoc(end: "open" | "cancelled"): Chat {
  const shell = (input: string, output: string, failed: boolean, parallel: boolean): Step => ({
    k: "tool", tool: "execute", input, output, failed, parallel,
    deltas: output ? output.split("\n").map((line) => `${line}\n`).slice(0, 12) : undefined,
  });
  return {
    name: `steered-heredoc-${end}`,
    family: "codex",
    turns: [
      { opener: { k: "prompt", text: "tell me a short story about a lighthouse keeper" }, end: { k: "completed" },
        steps: [{ k: "say", text: "Here it is.", cuts: [], message: 1 }] },
      {
        opener: { k: "prompt", text: "another one, longer, with a mystery in it" },
        end: { k: end },
        steps: [
          { k: "think", text: "Plan the story beats.", cuts: [5] },
          { k: "say", text: STORY, cuts: cutsOf(STORY, 23), message: 2 },
          { k: "steer", text: "then turn it into a little browser game", read: true },
          { k: "say", text: AFTER, cuts: cutsOf(AFTER, 11), message: 2 },
          { k: "say", text: "I\u2019ll write the story into a small canvas game you can open from Downloads.", cuts: [9, 30], message: 3 },
          shell(heredoc("index.html", 313, true), lines(40, "wrote line"), false, true),
          shell(heredoc("game.js", 107, false), "zsh: no such file or directory: ~/Downloads/gull-point", true, false),
          shell("ls -la ~/Downloads/gull-point", lines(6, "-rw-r--r--  1 keeper  staff"), false, false),
          shell(`node -e "${"require('fs').statSync(process.argv[1]); ".repeat(24)}" ~/Downloads/gull-point/index.html`, "", true, false),
          shell(heredoc("style.css", 60, false), "", false, false),
        ],
      },
    ],
  };
}

export type Fixture = { name: string; family: string; sessionId: string; records: EventRecord[]; chat?: Chat };

const CAP = 400;

const fromChat = (chat: Chat): Fixture => {
  const out = records(chat);
  return { name: chat.name, family: chat.family, sessionId: out[0]?.sessionId ?? "", records: out, chat };
};

const fromRecords = (name: string, list: EventRecord[]): Fixture => {
  const created = list.find((record) => record.kind === "created")?.msg as { harness?: string } | undefined;
  const capped = list.slice(0, CAP);
  return { name, family: created?.harness ?? "claude", sessionId: capped[0]?.sessionId ?? "", records: capped };
};

const here = new URL("../../../../../test/fixtures/", import.meta.url);

const ndjson = (path: string) =>
  readFileSync(new URL(path, here), "utf8").split("\n").filter((line) => line.trim()).map((line) => JSON.parse(line) as EventRecord);

/** Every fixed chat, in a stable order. */
export function fixtures(): Fixture[] {
  const out: Fixture[] = [fromChat(steeredHeredoc("open")), fromChat(steeredHeredoc("cancelled"))];
  const shrunk = new URL("metal-diff/", here);
  for (const file of (existsSync(shrunk) ? readdirSync(shrunk) : []).filter((name) => name.endsWith(".json")).sort()) {
    const saved = JSON.parse(readFileSync(new URL(file, shrunk), "utf8")) as { chat: Chat };
    out.push(fromChat({ ...saved.chat, name: `min/${file.replace(/\.json$/, "")}` }));
  }
  for (const name of Object.keys(SCENARIOS).sort()) {
    const scenario = SCENARIOS[name]!();
    out.push({ ...fromRecords(`scenario/${name}`, scenario.events), family: scenario.family ?? "claude", sessionId: scenario.sessionId });
  }
  for (const path of ["chat-sim/steer-messages.ndjson", "chat-sim/ask74-opencode-probe.ndjson", "claude-turn-groups.ndjson",
    "chat-sim/leo-0522-midturn-inbox.ndjson", "chat-sim/replay-lane-session.ndjson"])
    out.push(fromRecords(`recorded/${path}`, ndjson(path)));
  out.push(fromRecords("recorded/adopted-codex-turn", JSON.parse(readFileSync(new URL("adopted-codex-turn.events.json", here), "utf8"))));
  return out;
}
