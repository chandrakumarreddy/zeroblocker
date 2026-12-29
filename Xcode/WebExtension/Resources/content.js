(() => {
  const failed = new Set();
  let pending = [];
  let timer = null;

  const send = (message) => browser.runtime.sendMessage(message).catch(() => {});

  const flush = () => {
    timer = null;
    const urls = pending;
    pending = [];
    for (let start = 0; start < urls.length; start += 100) {
      send({ name: "failed", urls: urls.slice(start, start + 100) });
    }
  };

  addEventListener(
    "error",
    ({ isTrusted, target }) => {
      if (!isTrusted || !(target instanceof Element) || failed.size >= 1000) return;
      const url = target.currentSrc || target.src || target.data || target.href;
      if (typeof url !== "string" || !/^https?:/.test(url) || url.length > 2048 || failed.has(url)) return;
      failed.add(url);
      pending.push(url);
      timer ??= setTimeout(flush, 300);
    },
    true,
  );

  addEventListener("pageshow", ({ persisted }) => {
    if (!persisted) return;
    send({ name: "restored" });
    pending = [...failed];
    flush();
  });

  send({ name: "page" });
})();
