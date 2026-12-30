function transcriptText(response) {
  return [...response.matchAll(/"transcriptSegmentViewModel":\{"simpleText":("(?:[^"\\]|\\.)*")/g)]
    .map(([, text]) => JSON.parse(text))
    .join(" ");
}

function transcriptExcerpts(text) {
  if (text.length <= 3000) return text.match(/[^]{1,600}/g) ?? [];
  return [0, 1, 2, 3, 4].map((part) => {
    const start = Math.floor((part * (text.length - 600)) / 4);
    return text.slice(start, start + 600);
  });
}

function videoStatus(verdicts) {
  const count = (verdict) => verdicts.filter((value) => value === verdict).length;
  const waiting = count("waiting");
  const hidden = count("other");
  const skipped = count("unchecked");
  return [
    waiting > 0
      ? `Checking video ${verdicts.length - waiting + 1} of ${verdicts.length}`
      : `Checked ${verdicts.length} ${verdicts.length === 1 ? "video" : "videos"}`,
    `${hidden} hidden`,
    ...(skipped > 0 ? [`${skipped} could not be checked`] : []),
  ].join(" · ");
}

const panelStyle = `
  form, div { display: flex; align-items: center; gap: 0.75rem; }
  form { font: 400 14px/1.4 Roboto, Arial, sans-serif; color: var(--zeroblocker-text); }
  section { display: grid; gap: 0.75rem; padding: 1rem; border-radius: 0.75rem; background: var(--zeroblocker-panel); }
  div { min-height: 1.5rem; font: 400 13px/1.4 Roboto, Arial, sans-serif; color: var(--zeroblocker-text); }
  label { flex: none; font-weight: 500; }
  input { flex: 1; min-width: 0; padding: 0.5rem 0.75rem; border: 1px solid var(--zeroblocker-line); border-radius: 0.5rem; font: inherit; color: inherit; background: var(--zeroblocker-field); }
  span { flex: 1; }
  button { flex: none; padding: 0.25rem 0; border: 0; font: inherit; font-weight: 500; color: var(--zeroblocker-link); background: none; cursor: pointer; }
  form button { padding: 0.5rem 1rem; border-radius: 1.25rem; color: var(--zeroblocker-panel); background: var(--zeroblocker-text); }
  form button:disabled { opacity: 0.4; cursor: default; }
  progress { appearance: none; width: 100%; height: 0.25rem; border-radius: 0.25rem; overflow: hidden; }
  progress::-webkit-progress-bar { background: var(--zeroblocker-line); }
  progress::-webkit-progress-value { background: var(--zeroblocker-link); }
  :focus-visible { outline: 2px solid var(--zeroblocker-link); outline-offset: 2px; }
  [hidden] { display: none; }
`;

(() => {
  const problems = {
    "video-unsupported": "The YouTube search filter needs a device with Apple Intelligence, on version 26 or later.",
    "video-turned-off": "Turn on Apple Intelligence in System Settings to filter YouTube search.",
    "video-not-ready": "Apple Intelligence is still downloading. The YouTube search filter will work when it is done.",
  };
  const noFilter = { isOn: false, wish: "" };
  const transcripts = new Map();
  let filter = noFilter;
  let verdicts = new Map();
  let problem = null;
  let running = 0;
  let timer = null;
  let panel = null;

  const isActive = () => filter.isOn && location.pathname === "/results";

  const results = () =>
    [...document.querySelectorAll("ytd-search ytd-video-renderer")].flatMap((item) => {
      const link = item.querySelector("a#video-title");
      const id = link && new URL(link.href, location.href).searchParams.get("v");
      return id ? [{ item, id, title: link.textContent.trim() }] : [];
    });

  const clientVersion = () => {
    for (const { textContent } of document.scripts) {
      const match = textContent.match(/"INNERTUBE_CLIENT_VERSION":"([\d.]+)"/);
      if (match) return match[1];
    }
    return null;
  };

  const loadExcerpts = async (id) => {
    const response = await fetch("/youtubei/v1/get_panel?prettyPrint=false", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        context: { client: { clientName: "WEB", clientVersion: clientVersion() } },
        panelId: "PAmodern_transcript_view",
        params: btoa(`\xaa\x09\x0f\x0a\x0b${id}\x18\x01`),
      }),
    });
    if (!response.ok) throw new Error(`transcript-${response.status}`);
    return transcriptExcerpts(transcriptText(await response.text()));
  };

  const judge = async ({ item, id, title }, wish) => {
    const text = (selector) => item.querySelector(selector)?.textContent.trim().split("\n")[0] ?? "";
    const channel = text("ytd-channel-name a").slice(0, 100);
    const length = text("badge-shape").slice(0, 20);
    if (!transcripts.has(id)) transcripts.set(id, await loadExcerpts(id));
    const excerpts = transcripts.get(id);
    if (excerpts.length === 0) return "unchecked";
    const reply = await browser.runtime.sendMessage({
      name: "judgeVideo", id, wish, title: title.slice(0, 300), channel, length, excerpts,
    });
    if (reply?.problem) {
      problem = reply.problem;
      return "unchecked";
    }
    if (typeof reply?.isMatch !== "boolean") return "unchecked";
    return reply.isMatch ? "match" : "other";
  };

  const save = (changes) => browser.storage.local.set({ videoFilter: { ...filter, ...changes } });

  const makePanel = () => {
    const make = (tag, properties = {}, ...children) => {
      const made = Object.assign(document.createElement(tag), properties);
      made.append(...children);
      return made;
    };
    const host = make("div", { id: "zeroblocker-videos" });
    const input = make("input", {
      id: "wish", type: "text", maxLength: 300, autocomplete: "off",
      placeholder: "Coding tutorials on building AI agents, no hype or news",
    });
    const apply = make("button", { type: "submit", textContent: "Apply" });
    const form = make("form", {}, make("label", { htmlFor: "wish", textContent: "Show only" }), input, apply);
    const status = make("span");
    const show = make("button", { type: "button" });
    const off = make("button", { type: "button", textContent: "Turn off filter" });
    const progress = make("progress", { ariaLabel: "Videos checked" });
    status.setAttribute("role", "status");
    input.addEventListener("input", () => (apply.disabled = input.value.trim() === filter.wish));
    form.addEventListener("submit", (event) => {
      event.preventDefault();
      return save({ wish: input.value.trim() });
    });
    show.addEventListener("click", () => {
      document.querySelector("ytd-search").toggleAttribute("data-zeroblocker-shown");
      update();
    });
    off.addEventListener("click", () => save({ isOn: false }));
    for (const name of ["keydown", "keypress", "keyup"]) host.addEventListener(name, (event) => event.stopPropagation());
    host.attachShadow({ mode: "closed" }).append(
      make("style", { textContent: panelStyle }),
      make("section", {}, form, progress, make("div", {}, status, show, off)),
    );
    return { host, input, apply, status, show, progress };
  };

  const showPanel = (found) => {
    const place = isActive() && document.querySelector("ytd-search #primary");
    if (!place) {
      panel?.host.remove();
      return;
    }
    if (!panel) {
      panel = makePanel();
      panel.input.value = filter.wish;
      panel.apply.disabled = true;
    }
    const isShown = document.querySelector("ytd-search").hasAttribute("data-zeroblocker-shown");
    const values = found.map(({ id }) => verdicts.get(id) ?? "waiting");
    const hidden = values.filter((value) => value === "other").length;
    const waiting = values.filter((value) => value === "waiting").length;
    const message = !filter.wish
      ? "Describe the videos you want. Each transcript is checked, and videos that do not fit are hidden."
      : (problems[problem] ?? (values.length > 0 ? videoStatus(values) : "Waiting for results"));
    if (panel.status.textContent !== message) panel.status.textContent = message;
    panel.show.textContent = isShown ? "Hide them again" : `Show ${hidden} hidden`;
    panel.show.hidden = hidden === 0;
    panel.progress.max = Math.max(values.length, 1);
    panel.progress.value = values.length - waiting;
    panel.progress.hidden = !filter.wish || Boolean(problem) || waiting === 0;
    if (panel.host.parentElement !== place) place.prepend(panel.host);
  };

  const work = async () => {
    running += 1;
    for (;;) {
      const next = isActive() && filter.wish && !problem && results().find(({ id }) => !verdicts.has(id));
      if (!next) break;
      const current = verdicts;
      current.set(next.id, "waiting");
      current.set(next.id, await judge(next, filter.wish).catch(() => "unchecked"));
      update();
    }
    running -= 1;
  };

  function update() {
    clearTimeout(timer);
    timer = null;
    const isFiltering = isActive() && filter.wish && !problem;
    const found = results();
    for (const { item, id } of found) {
      const verdict = isFiltering ? (verdicts.get(id) ?? "waiting") : null;
      if (verdict === null) item.removeAttribute("data-zeroblocker");
      else if (item.getAttribute("data-zeroblocker") !== verdict) item.setAttribute("data-zeroblocker", verdict);
    }
    showPanel(isActive() ? found : []);
    while (isFiltering && running < 2 && found.some(({ id }) => !verdicts.has(id))) work();
  }

  const apply = (value) => {
    filter = value ?? noFilter;
    if (panel) {
      panel.input.value = filter.wish;
      panel.apply.disabled = true;
    }
    verdicts = new Map();
    problem = null;
    update();
  };

  const observer = new MutationObserver(() => {
    if (filter.isOn) timer ??= setTimeout(update, 200);
  });
  observer.observe(document.body, { childList: true, subtree: true, attributes: true, attributeFilter: ["href"] });

  browser.storage.onChanged.addListener((changes, area) => {
    if (area === "local" && changes.videoFilter) apply(changes.videoFilter.newValue);
  });
  browser.storage.local.get("videoFilter").then(({ videoFilter }) => apply(videoFilter));
})();
