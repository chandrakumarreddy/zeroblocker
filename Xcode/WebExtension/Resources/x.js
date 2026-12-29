(() => {
  const isObject = (value) => typeof value === "object" && value !== null;
  const isPromoted = (item) =>
    isObject(item?.itemContent?.promotedMetadata) || isObject(item?.item?.itemContent?.promotedMetadata);
  const isAdEntry = (entry) =>
    isPromoted(entry?.content) || (/^promoted-?tweet-/i.test(entry?.entryId ?? "") && isObject(entry.content));

  const prune = (value, depth = 0) => {
    if (!isObject(value) || depth > 12) return value;
    if (Array.isArray(value)) {
      value.forEach((item) => prune(item, depth + 1));
      return value;
    }
    if (Array.isArray(value.instructions)) {
      for (const instruction of value.instructions) {
        if (Array.isArray(instruction?.entries)) {
          instruction.entries = instruction.entries.filter((entry) => !isAdEntry(entry));
          for (const entry of instruction.entries) {
            const content = entry?.content;
            if (Array.isArray(content?.items)) content.items = content.items.filter((item) => !isPromoted(item));
          }
        }
        if (Array.isArray(instruction?.moduleItems)) {
          instruction.moduleItems = instruction.moduleItems.filter((item) => !isPromoted(item));
        }
      }
      return value;
    }
    Object.values(value).forEach((item) => prune(item, depth + 1));
    return value;
  };

  const clean = (value) => (isObject(value?.data) ? prune(value) : value);

  JSON.parse = new Proxy(JSON.parse, {
    apply: (target, owner, values) => clean(Reflect.apply(target, owner, values)),
  });

  Response.prototype.json = new Proxy(Response.prototype.json, {
    apply: (target, owner, values) => Reflect.apply(target, owner, values).then(clean),
  });
})();
