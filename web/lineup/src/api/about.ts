/**
 * What this server is (`GET /about`, docs/lineup-web.md): the assistant's name, the
 * languages it speaks, and the parts of the hub it offers. A server without the route
 * answers `404`: the app then keeps its defaults and shows every feature. A feature the
 * user turned off (docs/hub-api.md §2.5) is not listed: every screen, row, card and verb of
 * it checks `offers()`. A demo or mock hub leaves `features` out to show everything.
 */

import type { HubClient } from './client';

/** The parts of the app that need a part of the server some servers leave out. */
export const FEATURES = [
  'dev',
  'reminders',
  'handoffs',
  'sessions',
  'knowledge',
  'tasks',
  'guides',
  'meals',
  'requests',
  'jobs',
  'followups',
  'sentinel',
  'autonomy',
  // The Mails screen (docs/hub-api.md §25): absent from a hub that predates it.
  'mail_automations',
  // Veilles (docs/hub-api.md §26): absent from a hub that predates it.
  'watches',
  // Sending a draft after the user's tap on that exact email, and its settings: absent before.
  'mail_send',
  'payments',
  'chat',
  // The door, the car and a transfer proved on their own card (§20.5): absent from a hub that predates it.
  'proof_cards',
  // Emoji reactions in the chat, both ways (§20.9): absent from a hub that predates them.
  'chat_reactions',
  // The screen a chat message is written from (§20.10): absent from a hub that predates it.
  'chat_context',
  'portrait',
  'dreams',
  'location',
  // Choosing the main chats in Réglages (`/main-channels`).
  'main_channels',
  // Réglages › Comptes (docs/hub-api.md §28): absent from a hub that predates it.
  'accounts',
  // A login filled into the remote browser's page from the user's passwords: absent before.
  'password_fill',
  // Long-term goals and the Activity view (docs/hub-api.md §30): absent from a hub that predates it.
  'goals',
  // My profile and the day's targets (docs/hub-api.md §43): absent from a hub that predates it.
  'health_profile',
  // Animal translation, beta (§40): one animal's sounds learned from recordings; absent before.
  'animal_translation',
  // Projects: plans of dated steps whose validated ones are reminders (§33); absent before.
  'projects',
  // Talking to a session and starting one from the app (§8.4): absent from a hub that predates it.
  'sessions_remote',
  // A `!` command run in a session's folder from the composer (§8.4): absent before.
  'sessions_shell',
  // Saved quick commands that fill the `!` mode, per repo (§8.4): absent before.
  'sessions_quick_commands',
  // Each session's coding agent and new sessions with another agent than Claude Code (§8.4):
  // absent before, and every session is then Claude Code's.
  'sessions_agents',
  // One prompt raced by several agents or models, compared side by side, one kept (§8.10):
  // absent before, and New session starts one session only.
  'sessions_race',
  // A session's changes in its folder, and the user's notes on their lines (§8.12): absent
  // before, and the session screen offers no "Changes".
  'sessions_changes',
  // A session's files listed and opened read-only, and a file added from a trusted device (§8.21).
  'sessions_files',
  // A computer's worktrees listed with their size and git state, removed on demand, and the
  // branches its runner kept (§8.13): absent before, and Settings › Sessions lists none.
  'sessions_worktrees',
  // A session started from an issue or a pull request, on a base chosen in New session, and the
  // repo's prompt template for it (§8.4): absent before.
  'sessions_from_issue',
  // Today's one "Needs you" inbox (§5.1): the sessions' prompts in À traiter, what was opened
  // read on every device, the mutes and sounds. Absent from a hub that predates it.
  'needs_you',
  // Any row of À traiter marked handled, on every device, until something new happens on it.
  'needs_you_handled',
  // The Claude plan's gauges and each session's estimated cost (§8.6): absent before.
  'sessions_usage',
  // The live state of terminal sessions (§8.3 `live`), and their informational rows in "Needs
  // you" (§5.1, `live=1`): absent from a hub that predates it.
  'sessions_live_state',
  // Automations: prompts sent on a schedule or an event to a session or a job (§34); absent before.
  'automations',
  // Claude's plan on a session (§8.3 `plan`): absent from a hub that predates it.
  'sessions_plan',
  // A PR linked to a session or unlinked by hand (§8.8): absent from a hub that predates it.
  'sessions_pr_links_manual',
  // Rename, pin, archive, note and delete a session, and its "done means" line (§8.3): absent from a
  // hub that predates it.
  'sessions_manage',
  // A session's own one-line status and phase, shown on its row (§8.20).
  'sessions_status',
  // A session's PR news as lines, and the switch that fixes failed checks by itself (§8.14).
  'sessions_ci_watch',
  // An open handoff started as a coding session with the agent the user picks (§6.2).
  'handoff_sessions',
  // The hub signs the handoffs that run by themselves (§6.2).
  'handoff_signing',
  // Hand a session to another agent and continue one after its limit resets (§8.16).
  'sessions_handoff',
  // Each computer's battery, CPU, memory and disk (§8.9): absent from a hub that predates it.
  'computers_status',
  // Each computer's state, Wake and Sleep in Réglages › Appareils (§8.9): absent from a hub that
  // predates it; the computers then show without state or buttons.
  'computers_power',
  // A computer added from Réglages › Appareils with one code and one command to paste there
  // (POST /computers/setup, §8.11): absent from a hub that predates it; the app then offers no
  // "Add a computer" (the computers it lists stay, grouped).
  'computers_setup',
  // A computer's agent programs with their version, sign-in and update, its checks and its
  // connection log (§8.18): absent before, and the computer's page shows none of it.
  'computers_clis',
  // A computer's MCP servers and skills, and an off switch for the runs the app starts (§8.23): absent
  // before, and the computer's page and a session's rights page show none of it.
  'computers_mcp',
  // A session's dev servers, opened at the computer's own address and stopped from a trusted device (§8.15).
  'sessions_dev_servers',
  // Commit, push and open a pull request from a session's folder (§8.19), with texts drafted from the diff.
  'sessions_git',
  // A session's waiting messages edited, moved and merged, a failed one that pauses the queue, Continue
  // after a cut-off reply and one sub-agent or task stopped (§8.17): absent before, and none of it shows.
  'sessions_queue',
  'sessions_take_over',
  // An interactive terminal in a session's folder, each computer turning it on itself (§8.22).
  'sessions_terminal',
  // A session rewound to one of its messages (its files put back too) and forked from there (§8.25).
  'sessions_rewind',
  // The worker sessions a session started, above its transcript and under it in the list (§8.24).
  'sessions_workers',
  // Several accounts per agent on a computer, switched for the next runs from a trusted device (§8.27).
  'computers_accounts',
  // The agent time, sessions started and pull requests per week, computer and repository (§8.27).
  'sessions_stats',
  // A session's commands and skills for the `/` menu, and prompts saved per repository or for all (§8.26).
  'sessions_slash',
  'sessions_saved_prompts',
  // The start of Claude's latest reply on each session of the list (§8.3 `last_reply`).
  'sessions_last_reply',
  // A push when a run or a terminal session ends, and each device's delivery rules (§11.3).
  'sessions_alerts',
  // Local usage analytics, kept on the user's server (§35): absent from a hub that predates it,
  // and from one where the user turned it off; the app then sends nothing and shows no summary.
  'usage_analytics',
  // Réglages › Modèles and the switch by the chat's composer (§36): absent from a hub that
  // predates it, and from one with MODELS_IN_APP off; the server's model then answers alone.
  'models',
  // One listing of a watch hidden for good, and Hidden listings to bring it back (§26): absent
  // from a hub that predates it, and the watch then offers no Hide.
  'watches_hide',
  // The sites a watch's runs reached, in its "…" menu (§26): absent from a hub that predates it,
  // and the watch then offers no Sites visited.
  'watches_visited',
  // Connected tools: tokens for tools that read Lineup over MCP and the messages they ask to send (§39).
  'mcp_server',
  'mcp_sign_in',
  'mcp_notes',
  // Réglages › Comptes bancaires (§41): the read-only bank connector; absent when not configured.
  'banking',
  // The notes the server writes from the coding sessions, on the knowledge map's panel (§14.8).
  'session_notes',
  // The notes on one subject brought together each night, and undone from there (§14.9).
  'kb_merge_notes',
  // The Pro hub's Qonto part: each organisation's accounts, unpaid invoices and drafts (`GET /qonto`).
  'qonto',
] as const;

export type Feature = (typeof FEATURES)[number];

export interface About {
  assistant_name: string;
  /** BCP 47 codes, the server's own language first: the app speaks it unless the device chose. */
  languages: string[];
  /** Absent: every feature. */
  features?: string[];
  /**
   * What the server's API may be relied on for (docs/compat.md). Absent: 0, a server of 1.3.0
   * or before. A screen that needs a route a level brought checks `apiLevel()` first, and
   * still reads a `404` as "not on this server".
   */
  api_level?: number;
  /** The server's release ("1.4.0"), told to a paired device only. */
  version?: string;
  /** The picture the user chose for the assistant (`<sha256>.jpg`, §44); absent: its initial. */
  assistant_face?: string;
  /** The chosen face's expressions, each one's picture (`<sha256>.jpg`); absent without any (§44). */
  assistant_expressions?: Record<string, string>;
  /** How the face moves as it takes one of these expressions; only those that move (§44.1). */
  assistant_expression_motions?: Record<string, string>;
}

export function getAbout(client: HubClient): Promise<About> {
  return client.request<About>('/about');
}
