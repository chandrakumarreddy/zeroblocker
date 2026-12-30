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
  const skipped = count("unchecked");
  return [
    waiting > 0 ? `Checking transcripts, ${verdicts.length - waiting} of ${verdicts.length} done` : "Transcripts checked",
    `${count("other")} hidden`,
    ...(skipped > 0 ? [`${skipped} could not be checked`] : []),
  ].join(" · ");
}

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
  let bar = null;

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

  const showBar = (found) => {
    if (!isActive() || (found.length === 0 && !problem && filter.wish)) {
      bar?.remove();
      return;
    }
    if (!bar) {
      bar = document.createElement("div");
      bar.id = "zeroblocker-videos";
      const status = document.createElement("span");
      const button = document.createElement("button");
      status.setAttribute("role", "status");
      button.type = "button";
      button.addEventListener("click", () => {
        document.querySelector("ytd-search")?.toggleAttribute("data-zeroblocker-shown");
        update();
      });
      bar.append(status, button);
    }
    const [status, button] = bar.children;
    const isShown = document.querySelector("ytd-search")?.hasAttribute("data-zeroblocker-shown");
    const values = found.map(({ id }) => verdicts.get(id) ?? "waiting");
    const message = !filter.wish
      ? "Describe the videos you want in the ZeroBlocker popup."
      : (problems[problem] ?? videoStatus(values));
    if (status.textContent !== message) status.textContent = message;
    const label = isShown ? "Hide them" : "Show hidden";
    if (button.textContent !== label) button.textContent = label;
    button.hidden = !values.includes("other");
    if (!bar.isConnected) document.body.append(bar);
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
    const found = isActive() ? results() : [];
    for (const { item, id } of found) {
      const verdict = isFiltering ? (verdicts.get(id) ?? "waiting") : null;
      if (verdict === null) item.removeAttribute("data-zeroblocker");
      else if (item.getAttribute("data-zeroblocker") !== verdict) item.setAttribute("data-zeroblocker", verdict);
    }
    showBar(found);
    while (isFiltering && running < 2 && found.some(({ id }) => !verdicts.has(id))) work();
  }

  const apply = (value) => {
    filter = value ?? noFilter;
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
