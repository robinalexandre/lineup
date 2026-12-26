// The setup page (scripts/setup_web.py). Loads nothing from elsewhere; every call goes to
// this server, with the session's CSRF token. The setup secret, when the link carries it
// after "#", never reaches the server's logs: the fragment is never sent with a request,
// it is posted once to /setup/api/unlock and then taken out of the address bar.

const API = '/setup/api';
const KEY_PAGES = {
  anthropic: 'https://console.anthropic.com/settings/keys',
  openai: 'https://platform.openai.com/api-keys',
  mistral: 'https://console.mistral.ai/api-keys',
  gemini: 'https://aistudio.google.com/apikey',
  groq: 'https://console.groq.com/keys',
  openrouter: 'https://openrouter.ai/keys',
  opencode: 'https://opencode.ai/console',
};
const DEFAULT_MODEL = { anthropic: 'claude-sonnet-5-6', 'claude-subscription': 'claude-sonnet-5-6' };
const STEPS = ['you', 'model', 'home', 'features', 'pair'];

let words = {};
const PAGE_LANGUAGES = ['en', 'fr', 'es', 'zh'];
let lang = PAGE_LANGUAGES.find((code) => (navigator.language || 'en').toLowerCase().startsWith(code)) || 'en';
let csrf = '';
let config = null;
let found = null;
let chat = null;
// The items turned on, by key (lineup_agent/feature_groups.py); the groups folded open.
let chosen = null;
const opened = new Set();
let telegramBox = null;
// The knowledge base's optional "Sync with a Git repository", under its item.
let kbGitBox = null;

const $ = (id) => document.getElementById(id);

function t(key, values = {}) {
  const text = (words[lang] && words[lang][key]) || words.en[key] || key;
  return text.replace(/\{(\w+)\}/g, (_, name) => String(values[name] ?? ''));
}

// The assistant's language follows the page's when the server offers it, else stays English.
function chooseLanguage() {
  const offered = [...$('language').options].some((option) => option.value === lang);
  $('language').value = offered ? lang : 'en';
}

function translate() {
  document.documentElement.lang = lang;
  document.title = t('title');
  for (const el of document.querySelectorAll('[data-t]')) el.textContent = t(el.dataset.t);
  $('ui-lang').value = lang;
  if (config) {
    drawProviders();
    drawGroups();
  }
}

function items() {
  return config.groups.flatMap((group) => group.items);
}

function item(key) {
  return items().find((each) => each.key === key);
}

// What an item needs comes on with it; what needs an item goes off with it.
function turn(key, on) {
  if (on) {
    if (chosen.has(key)) return;
    chosen.add(key);
    for (const needed of item(key)?.requires || []) turn(needed, true);
  } else {
    if (!chosen.has(key) || item(key)?.fixed) return;
    chosen.delete(key);
    for (const other of items()) if (other.requires.includes(key)) turn(other.key, false);
  }
}

function waiting() {
  return items().filter((each) => each.connect && chosen.has(each.key)
    && !(each.key === 'telegram' && $('tg_token').value.trim())).length;
}

function drawSummary() {
  const count = waiting();
  $('features-summary').textContent = count
    ? t('features_summary', { count }) : t('features_summary_none');
}

function drawGroups() {
  if (!chosen) chosen = new Set(items().filter((each) => each.default).map((each) => each.key));
  const box = $('groups');
  // Drawn again on each change: the switch in use keeps the focus.
  const focused = document.activeElement?.dataset?.focus;
  telegramBox.remove();
  kbGitBox.remove();
  box.replaceChildren();
  for (const group of config.groups) {
    const section = document.createElement('section');
    section.className = 'group';
    const head = document.createElement('div');
    head.className = 'group-head';
    const title = document.createElement('h2');
    title.id = `group-${group.key}`;
    const emoji = document.createElement('span');
    emoji.className = 'emoji';
    emoji.setAttribute('aria-hidden', 'true');
    emoji.textContent = group.emoji;
    title.append(emoji, t(`group_${group.key}`));
    const free = group.items.filter((each) => !each.fixed);
    const on = free.filter((each) => chosen.has(each.key)).length;
    const all = document.createElement('label');
    all.className = 'switch';
    const toggle = document.createElement('input');
    toggle.type = 'checkbox';
    toggle.setAttribute('aria-describedby', title.id);
    toggle.checked = free.length > 0 && on === free.length;
    toggle.indeterminate = on > 0 && on < free.length;
    toggle.disabled = free.length === 0;
    toggle.dataset.focus = `all-${group.key}`;
    toggle.addEventListener('change', () => {
      for (const each of free) turn(each.key, toggle.checked);
      drawGroups();
    });
    const allText = document.createElement('span');
    allText.textContent = t('all_on', { count: group.items.length });
    all.append(toggle, allText);
    head.append(title, all);

    const details = document.createElement('details');
    details.open = opened.has(group.key);
    details.addEventListener('toggle', () => {
      if (details.open) opened.add(group.key); else opened.delete(group.key);
    });
    const summary = document.createElement('summary');
    summary.textContent = t('details', {
      on: group.items.filter((each) => chosen.has(each.key)).length, count: group.items.length,
    });
    const list = document.createElement('ul');
    list.className = 'items';
    for (const each of group.items) {
      const li = document.createElement('li');
      const label = document.createElement('label');
      label.className = 'item';
      const input = document.createElement('input');
      input.type = 'checkbox';
      input.checked = chosen.has(each.key);
      input.disabled = each.fixed;
      input.dataset.focus = `item-${each.key}`;
      input.addEventListener('change', () => {
        turn(each.key, input.checked);
        drawGroups();
      });
      const text = document.createElement('span');
      text.className = 'text';
      const name = document.createElement('span');
      name.className = 'name';
      name.textContent = t(`item_${each.key}`);
      if (each.connect || each.fixed) {
        const badge = document.createElement('span');
        badge.className = each.fixed ? 'badge fixed' : 'badge';
        badge.textContent = t(each.fixed ? 'always_on' : 'to_connect');
        name.append(' ', badge);
      }
      const hint = document.createElement('span');
      hint.className = 'hint';
      hint.textContent = t(`item_${each.key}_hint`);
      text.append(name, hint);
      label.append(input, text);
      li.append(label);
      if (each.key === 'telegram') {
        telegramBox.hidden = !chosen.has('telegram');
        li.append(telegramBox);
      }
      if (each.key === 'kb' && config.kb_git) {
        kbGitBox.hidden = !chosen.has('kb');
        li.append(kbGitBox);
      }
      list.append(li);
    }
    details.append(summary, list);
    section.append(head, details);
    box.append(section);
  }
  drawSummary();
  if (focused) box.querySelector(`[data-focus="${focused}"]`)?.focus({ preventScroll: true });
}

function show(id) {
  for (const section of document.querySelectorAll('main > .card')) section.hidden = section.id !== id;
  const step = STEPS.indexOf(id === 'wait' ? 'pair' : id);
  $('steps').hidden = step < 0;
  for (const item of $('steps').children) {
    const index = STEPS.indexOf(item.dataset.step);
    item.classList.toggle('current', index === step);
    item.classList.toggle('done', index < step);
  }
  const first = $(id).querySelector('input:not([type=hidden]), select, button.primary');
  if (first && id !== 'loading') first.focus({ preventScroll: true });
  window.scrollTo(0, 0);
}

function error(id, text) {
  const el = $(id);
  el.textContent = text || '';
  el.hidden = !text;
}

async function call(path, body) {
  const options = body === undefined
    ? { credentials: 'same-origin' }
    : {
        method: 'POST',
        credentials: 'same-origin',
        headers: { 'Content-Type': 'application/json', 'X-Setup-CSRF': csrf },
        body: JSON.stringify(body),
      };
  const response = await fetch(`${API}/${path}`, options);
  let data = {};
  try { data = await response.json(); } catch { data = {}; }
  return { status: response.status, data };
}

function closed(reason) {
  $('closed-text').textContent = t(`closed_${reason}`) || '';
  show('closed');
}

async function unlock(secret, fromLink) {
  const { status, data } = await call('unlock', { secret });
  if (status === 200) {
    csrf = data.csrf;
    config = data;
    drawProviders();
    drawGroups();
    show('you');
    return;
  }
  if (status === 410) return closed(data.reason);
  show('unlock');
  if (status === 429) error('unlock-error', t('unlock_slow', { seconds: data.retry }));
  else if (fromLink) error('unlock-error', t('unlock_link_wrong'));
  else if (status === 401) error('unlock-error', t('unlock_wrong', { left: data.left }));
  else error('unlock-error', t('error_generic'));
}

function drawProviders() {
  const box = $('providers');
  const picked = box.querySelector('input:checked')?.value || 'anthropic';
  box.replaceChildren();
  for (const name of config.providers) {
    const label = document.createElement('label');
    label.className = 'choice';
    const input = document.createElement('input');
    input.type = 'radio';
    input.name = 'provider';
    input.value = name;
    input.checked = name === picked;
    input.addEventListener('change', providerChanged);
    const span = document.createElement('span');
    span.textContent = t(`provider_${name}`);
    label.append(input, span);
    box.append(label);
  }
  providerChanged();
}

function provider() {
  return $('providers').querySelector('input:checked')?.value || 'anthropic';
}

function providerChanged() {
  const name = provider();
  const subscription = name === config.subscription;
  const chatgpt = name === config.chatgpt;
  const copilot = name === config.copilot;
  const keyless = config.keyless.includes(name);
  $('model-subscription').hidden = !subscription;
  $('model-chatgpt').hidden = !chatgpt;
  $('model-copilot').hidden = !copilot;
  $('copilot-settings').href = 'https://github.com/settings/copilot';
  $('model-opencode').hidden = name !== 'opencode';
  $('model-key').hidden = copilot;
  $('model-url').hidden = name !== 'openai-compatible';
  $('api-key-label').textContent = t(subscription || chatgpt || keyless ? 'model_key_optional' : 'model_key');
  const page = KEY_PAGES[subscription ? 'anthropic' : chatgpt ? 'openai' : name];
  $('key-link').hidden = !page;
  if (page) $('key-link').href = page;
  $('model_name').placeholder = DEFAULT_MODEL[name] || '';
  $('model-name-hint').hidden = Boolean(DEFAULT_MODEL[name]) || chatgpt || copilot;
  error('model-error', '');
}

function answers() {
  return {
    language: $('language').value,
    timezone: $('timezone').value.trim(),
    assistant_name: $('assistant_name').value.trim(),
    user_name: $('user_name').value.trim(),
    model: {
      provider: provider(),
      api_key: $('api_key').value.trim(),
      model: $('model_name').value.trim(),
      base_url: $('base_url').value.trim(),
      subscription_token: $('subscription_token').value.trim(),
    },
    home: found
      ? { city: $('city').value.trim(), latitude: found.latitude, longitude: found.longitude,
          country_code: found.country_code || '' }
      : { city: $('city').value.trim() },
    features: [...chosen],
    telegram: chosen.has('telegram')
      ? { token: $('tg_token').value.trim(), chat_id: chat ? String(chat.id) : '' }
      : {},
    kb_git: chosen.has('kb') && config.kb_git && $('kb_repo').value.trim()
      ? { repo: $('kb_repo').value.trim(), token: $('kb_token').value.trim() }
      : {},
  };
}

const FIELD_STEP = {
  assistant_name: 'you', user_name: 'you', language: 'you', timezone: 'you', identity: 'you',
  provider: 'model', api_key: 'model', model_name: 'model', base_url: 'model',
  subscription_token: 'model', city: 'home', telegram_token: 'features',
  telegram_chat: 'features', features: 'features', kb_repo: 'features', kb_token: 'features',
};
const FIELD_ERROR = {
  you: 'you-error', model: 'model-error', home: 'city-error', features: 'finish-error',
};

function checkModel() {
  const a = answers().model;
  const keyless = config.keyless.includes(a.provider);
  if (a.provider === config.subscription && !a.subscription_token) return 'subscription_token';
  if (a.provider === 'openai-compatible' && !/^https?:\/\/\S+$/.test(a.base_url)) return 'base_url';
  if (a.provider === config.copilot) return '';
  if (a.provider === config.chatgpt) return a.api_key && !a.model ? 'model_name' : '';
  if (a.provider !== config.subscription && !keyless && !a.api_key) return 'api_key';
  if (!DEFAULT_MODEL[a.provider] && !a.model) return 'model_name';
  return '';
}

async function finish() {
  $('finish').disabled = true;
  const { status, data } = await call('finish', { answers: answers() });
  $('finish').disabled = false;
  if (status === 200) {
    show('wait');
    waitForAgent();
    return;
  }
  if (status === 400 && data.field) {
    const step = FIELD_STEP[data.field] || 'features';
    show(step);
    error(FIELD_ERROR[step], t(`error_answer_${data.field}`, {}) || t('error_generic'));
    return;
  }
  error('finish-error', t(status === 403 ? 'error_locked' : 'error_generic'));
}

async function waitForAgent() {
  let answer;
  try {
    answer = await call('progress');
  } catch {
    // A restart of the server's proxy, the network: try again.
    setTimeout(waitForAgent, 4000);
    return;
  }
  const { status, data } = answer;
  if (status === 403) return error('finish-error', t('error_locked'));
  if (data.stage === 'failed') return show('failed');
  if (data.stage === 'ready') return pair();
  $('wait-text').textContent = t(`wait_${data.stage}`) || t('wait_waiting');
  setTimeout(waitForAgent, 4000);
}

async function pair(fresh = false) {
  let answer = { status: 0, data: {} };
  try { answer = await call('pair', fresh === true ? { new: true } : {}); } catch { /* again below */ }
  const { status, data } = answer;
  if (status === 202) {
    // The server mints it: asked for, not there yet.
    setTimeout(pair, 2000);
    return;
  }
  if (status !== 200) {
    show('wait');
    setTimeout(waitForAgent, 4000);
    return;
  }
  $('qr').src = `${API}/pair.svg?${Date.now()}`;
  $('qr').alt = data.link;
  $('web-link').href = data.web_link;
  const until = data.expires_at ? new Date(data.expires_at) : null;
  $('pair-expires').textContent = until
    ? t('pair_expires', { time: until.toLocaleTimeString(lang, { hour: '2-digit', minute: '2-digit' }) })
    : '';
  show('pair');
  engineNote();
}

// The program the assistant answers with on a subscription (Claude Code) is fetched at
// its first start: said here until it is ready.
async function engineNote() {
  let state;
  try { state = (await call('progress')).data.engine; } catch { /* asked again below */ }
  const note = $('pair-engine');
  note.hidden = !state;
  if (!state) return;
  note.textContent = t(state === 'failed' ? 'engine_failed' : 'engine_installing');
  if (state !== 'failed') setTimeout(engineNote, 5000);
}

function wire() {
  $('ui-lang').addEventListener('change', (event) => {
    lang = event.target.value;
    chooseLanguage();
    translate();
  });
  $('unlock').addEventListener('submit', (event) => {
    event.preventDefault();
    error('unlock-error', '');
    unlock($('code').value, false);
  });
  for (const button of document.querySelectorAll('[data-back]')) {
    button.addEventListener('click', () => show(button.dataset.back));
  }
  $('you').addEventListener('submit', (event) => { event.preventDefault(); show('model'); });
  $('model').addEventListener('submit', (event) => {
    event.preventDefault();
    const problem = checkModel();
    if (problem) return error('model-error', t(`error_answer_${problem}`));
    error('model-error', '');
    show('home');
  });
  $('city').addEventListener('input', () => { found = null; $('city-found').hidden = true; });
  $('city-lookup').addEventListener('click', async () => {
    error('city-error', '');
    const name = $('city').value.trim();
    if (!name) return;
    const { status, data } = await call('city', { name, language: $('language').value });
    if (status !== 200) return error('city-error', t(status === 403 ? 'error_locked' : 'error_generic'));
    found = data.found;
    $('city-found').hidden = false;
    $('city-found').textContent = found
      ? t('home_found', { name: found.name, country: found.country || '', lat: found.latitude.toFixed(3),
                          lon: found.longitude.toFixed(3) })
      : t('home_none');
  });
  $('home').addEventListener('submit', (event) => {
    event.preventDefault();
    if ($('city').value.trim() && !found) return error('city-error', t('error_answer_city'));
    show('features');
  });
  $('tg_token').addEventListener('input', () => {
    chat = null;
    $('tg-found').hidden = true;
    drawSummary();
  });
  $('tg-find').addEventListener('click', async () => {
    error('tg-error', '');
    const { status, data } = await call('telegram', { token: $('tg_token').value.trim() });
    if (status === 400) return error('tg-error', t('error_answer_telegram_token'));
    if (status !== 200) return error('tg-error', t('error_generic'));
    chat = data.chat;
    $('tg-found').hidden = false;
    $('tg-found').textContent = chat ? t('tg_found', { name: chat.name || '', id: chat.id }) : t('tg_none');
  });
  $('features').addEventListener('submit', (event) => {
    event.preventDefault();
    error('finish-error', '');
    finish();
  });
  $('pair-again').addEventListener('click', () => pair(true));
  $('done').addEventListener('click', async () => {
    await call('done', {});
    show('finished');
  });
}

async function start() {
  telegramBox = $('telegram');
  kbGitBox = $('kb-git');
  words = await (await fetch('/setup/strings.json')).json();
  chooseLanguage();
  $('timezone').value = Intl.DateTimeFormat().resolvedOptions().timeZone || 'UTC';
  translate();
  wire();
  const secret = takeSecret();
  // Reloaded in the browser that unlocked it: the session goes on, its secret is spent.
  const resumed = await call('session');
  if (resumed.status === 200 && resumed.data.csrf) {
    csrf = resumed.data.csrf;
    config = resumed.data;
    $('plain-http').hidden = !config.plain_http;
    drawProviders();
    drawGroups();
    const { data: progress } = await call('progress');
    if (progress.stage && progress.stage !== 'answers') {
      show('wait');
      return waitForAgent();
    }
    return show('you');
  }
  const { data } = await call('info');
  // Served without HTTPS on the home network: said before the code is typed.
  $('plain-http').hidden = !data.plain_http;
  if (!data.open) return closed(data.reason || 'expired');
  if (secret) return unlock(secret, true);
  show('unlock');
  // The link opened in a tab already on this page: the same page, a new "#".
  window.addEventListener('hashchange', () => {
    const later = takeSecret();
    if (later && !csrf) unlock(later, true);
  });
}

function takeSecret() {
  const secret = decodeURIComponent(location.hash.slice(1));
  if (secret) history.replaceState(null, '', location.pathname);
  return secret;
}

start();
