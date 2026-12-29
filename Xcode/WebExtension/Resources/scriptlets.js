function runScriptlets(entries) {
  const nativeToString = Function.prototype.toString;
  const isObject = (value) => (typeof value === "object" && value !== null) || typeof value === "function";
  const noop = () => {};

  const matcher = (text = "") => {
    const isNegated = text.startsWith("!");
    const pattern = isNegated ? text.slice(1) : text;
    const expression = /^\/(.+)\/([a-z]*)$/s.exec(pattern);
    const regex = expression && new RegExp(expression[1], expression[2].replace(/[gy]/g, ""));
    const matches = regex
      ? (value) => regex.test(value)
      : (value) => pattern === "" || pattern === "*" || value.includes(pattern);
    return isNegated ? (value) => !matches(value) : matches;
  };

  const source = (value) => {
    try {
      return typeof value === "function" ? Reflect.apply(nativeToString, value, []) : String(value);
    } catch {
      return "";
    }
  };

  const wrap = (owner, name, apply) => {
    const original = owner?.[name];
    if (typeof original !== "function") return;
    owner[name] = new Proxy(original, { apply });
  };

  const trap = (chain, handler) => {
    const installed = new WeakMap();
    const install = (owner, names) => {
      const [name, ...rest] = names;
      const descriptor = Object.getOwnPropertyDescriptor(owner, name);
      if (descriptor?.get && installed.get(descriptor.get) === names.length) return;
      if (descriptor && !descriptor.configurable) {
        if (rest.length > 0 && isObject(owner[name])) install(owner[name], rest);
        return;
      }
      let current = descriptor?.get ? undefined : owner[name];
      const read = () => (descriptor?.get ? Reflect.apply(descriptor.get, owner, []) : current);
      const write = (value) => {
        if (descriptor?.set) Reflect.apply(descriptor.set, owner, [value]);
        else current = value;
      };
      if (rest.length === 0) {
        const get = () => handler.get(read);
        installed.set(get, names.length);
        Object.defineProperty(owner, name, {
          configurable: true,
          enumerable: descriptor?.enumerable ?? true,
          get,
          set: (value) => handler.set(value, write),
        });
        return;
      }
      if (isObject(owner[name])) {
        install(owner[name], rest);
        if (descriptor?.get) return;
      }
      installed.set(read, names.length);
      Object.defineProperty(owner, name, {
        configurable: true,
        enumerable: descriptor?.enumerable ?? true,
        get: read,
        set: (value) => {
          write(value);
          if (isObject(value)) install(value, rest);
        },
      });
    };
    const names = chain.replace(/^window\./, "").split(".");
    if (names.some((name) => name === "")) throw new TypeError("invalid property chain");
    install(window, names);
  };

  const token = `zb${Math.random().toString(36).slice(2)}`;
  let isTokenHandled = false;
  const abort = () => {
    if (!isTokenHandled) {
      isTokenHandled = true;
      addEventListener(
        "error",
        (event) => {
          if (!String(event.message).includes(token)) return;
          event.preventDefault();
          event.stopImmediatePropagation();
        },
        true,
      );
    }
    throw new ReferenceError(token);
  };

  const constants = new Map([
    ["undefined", () => undefined],
    ["null", () => null],
    ["true", () => true],
    ["false", () => false],
    ["", () => ""],
    ["emptyStr", () => ""],
    ["yes", () => "yes"],
    ["no", () => "no"],
    ["on", () => "on"],
    ["off", () => "off"],
    ["emptyArr", () => []],
    ["emptyObj", () => ({})],
    ["noopFunc", () => function () {}],
    ["noopCallbackFunc", () => () => function () {}],
    ["trueFunc", () => () => true],
    ["falseFunc", () => () => false],
    [
      "throwFunc",
      () => () => {
        throw new Error();
      },
    ],
    ["noopPromiseResolve", () => () => Promise.resolve(new Response())],
    ["noopPromiseReject", () => () => Promise.reject(new Error())],
  ]);

  const constant = (text) => {
    const name = text === "''" ? "" : text;
    if (constants.has(name)) return constants.get(name)();
    if (/^-?\d+(\.\d+)?$/.test(name) && Math.abs(Number(name)) <= 32767) return Number(name);
    throw new TypeError("unsupported constant");
  };

  const preventTimer = (name, callbackText = "", delayText = "") => {
    if (callbackText === "" && delayText === "") return;
    const matchesCallback = matcher(callbackText);
    const isDelayNegated = delayText.startsWith("!");
    const delay = parseInt(isDelayNegated ? delayText.slice(1) : delayText, 10);
    const matchesDelay = (value) =>
      Number.isNaN(delay) || (Math.trunc(Number(value) || 0) === delay) !== isDelayNegated;
    wrap(window, name, (target, owner, values) => {
      const [callback, time, ...rest] = values;
      const isMatch = matchesCallback(source(callback)) && matchesDelay(time);
      return Reflect.apply(target, owner, isMatch ? [noop, time, ...rest] : values);
    });
  };

  const requestMatcher = (text) => {
    const tests = text
      .split(/\s+/)
      .filter(Boolean)
      .map((part) => {
        const property = /^(url|method|mode|credentials|cache|redirect|referrer|integrity|body):(.*)$/s.exec(part);
        return property ? [property[1], matcher(property[2])] : ["url", matcher(part)];
      });
    return (request) => tests.every(([name, matches]) => matches(String(request[name] ?? "")));
  };

  const absolute = (address) =>
    URL.canParse(address, document.baseURI) ? new URL(address, document.baseURI).href : String(address);

  const emptyBody = (type) => ({ emptyObj: "{}", emptyArr: "[]" })[type] ?? "";

  const pathTokens = (text) =>
    text
      .split(/\s+/)
      .filter(Boolean)
      .map((path) => path.split("."));

  const children = (value, name) => {
    if (!isObject(value)) return [];
    if (name === "[]") return Array.isArray(value) ? Object.keys(value) : [];
    if (name === "{}") return Array.isArray(value) ? [] : Object.keys(value);
    if (name === "*") return Object.keys(value);
    return Object.hasOwn(value, name) ? [name] : [];
  };

  const hasPath = (value, [name, ...rest]) =>
    children(value, name).some((key) => rest.length === 0 || hasPath(value[key], rest));

  const deletePath = (value, [name, ...rest]) => {
    if (name === "[-]") {
      if (!Array.isArray(value)) return;
      for (let index = value.length - 1; index >= 0; index -= 1) {
        if (rest.length === 0 || hasPath(value[index], rest)) value.splice(index, 1);
      }
      return;
    }
    for (const key of children(value, name).reverse()) {
      if (rest.length > 0) deletePath(value[key], rest);
      else if (Array.isArray(value)) value.splice(Number(key), 1);
      else delete value[key];
    }
  };

  const watchElements = (change, timing) => {
    const isLasting = /\bstay\b/.test(timing);
    let isQueued = false;
    const run = () => {
      isQueued = false;
      change();
    };
    const observer = new MutationObserver(() => {
      if (isQueued) return;
      isQueued = true;
      requestAnimationFrame(run);
    });
    const start = () => {
      run();
      observer.observe(document, { attributes: true, childList: true, subtree: true });
    };
    const finish = () => {
      run();
      if (!isLasting) observer.disconnect();
    };
    if (/\bcomplete\b/.test(timing) && document.readyState !== "complete") {
      addEventListener("load", isLasting ? start : run, { once: true });
      return;
    }
    start();
    if (document.readyState === "complete") finish();
    else addEventListener("load", finish, { once: true });
  };

  const names = (text) =>
    text
      .split(/\s*\|\s*/)
      .map((name) => name.trim())
      .filter(Boolean);

  const table = new Map();
  const define = (aliases, run) => aliases.split(" ").forEach((alias) => table.set(alias, run));

  define("set-constant set", (chain, text = "") => {
    const value = constant(text);
    trap(chain, { get: () => value, set: noop });
  });

  define("abort-on-property-read aopr", (chain) => {
    trap(chain, { get: abort, set: noop });
  });

  define("abort-on-property-write aopw", (chain) => {
    trap(chain, { get: (read) => read(), set: abort });
  });

  define(
    "abort-current-inline-script acis abort-current-script acs",
    (chain, text = "") => {
      const matches = matcher(text);
      const self = document.currentScript;
      const check = () => {
        const script = document.currentScript;
        if (!script || script === self || script.src || !matches(script.textContent)) return;
        abort();
      };
      trap(chain, {
        get: (read) => {
          check();
          return read();
        },
        set: (value, write) => {
          check();
          write(value);
        },
      });
    },
  );

  define("prevent-setTimeout no-setTimeout-if nostif setTimeout-defuser", (callback, delay) =>
    preventTimer("setTimeout", callback, delay),
  );

  define("prevent-setInterval no-setInterval-if nosiif setInterval-defuser", (callback, delay) =>
    preventTimer("setInterval", callback, delay),
  );

  define("prevent-fetch no-fetch-if", (text = "", body = "", type = "") => {
    if (text === "") return;
    const matches = requestMatcher(text);
    wrap(window, "fetch", (target, owner, values) => {
      const [input, options] = values;
      const isRequest = input instanceof Request;
      const url = absolute(isRequest ? input.url : String(input));
      const method = options?.method ?? (isRequest ? input.method : "GET");
      if (!matches({ ...options, method, url })) return Reflect.apply(target, owner, values);
      const response = new Response(emptyBody(body), { status: 200, statusText: "OK" });
      Object.defineProperties(response, {
        url: { value: url },
        type: { value: type || "basic" },
      });
      return Promise.resolve(response);
    });
  });

  define("prevent-xhr no-xhr-if", (text = "", body = "") => {
    if (text === "") return;
    const matches = requestMatcher(text);
    const blocked = new WeakMap();
    wrap(XMLHttpRequest.prototype, "open", (target, request, values) => {
      const [method, address] = values;
      const url = absolute(String(address));
      if (matches({ method, url })) blocked.set(request, url);
      else blocked.delete(request);
      return Reflect.apply(target, request, values);
    });
    wrap(XMLHttpRequest.prototype, "send", (target, request, values) => {
      if (!blocked.has(request)) return Reflect.apply(target, request, values);
      const text = emptyBody(body);
      const responses = {
        "": () => text,
        text: () => text,
        json: () => (text === "" ? null : JSON.parse(text)),
        arraybuffer: () => new TextEncoder().encode(text).buffer,
        blob: () => new Blob([text]),
        document: () => new DOMParser().parseFromString("", "text/html"),
      };
      const type = request.responseType;
      const response = (responses[type] ?? responses[""])();
      const properties = { readyState: 4, status: 200, statusText: "OK", responseURL: blocked.get(request), response };
      if (type === "" || type === "text") properties.responseText = text;
      setTimeout(() => {
        for (const [name, value] of Object.entries(properties)) {
          Object.defineProperty(request, name, { configurable: true, value });
        }
        for (const name of ["readystatechange", "load", "loadend"]) request.dispatchEvent(new Event(name));
      }, 1);
      return undefined;
    });
  });

  define("prevent-addEventListener addEventListener-defuser aeld", (type = "", handler = "") => {
    if (type === "" && handler === "") return;
    const matchesType = matcher(type);
    const matchesHandler = matcher(handler);
    wrap(EventTarget.prototype, "addEventListener", (target, owner, values) => {
      const listener = values[1];
      const text = source(typeof listener === "function" ? listener : listener?.handleEvent);
      if (matchesType(String(values[0])) && matchesHandler(text)) return undefined;
      return Reflect.apply(target, owner, values);
    });
  });

  define("json-prune", (paths = "", required = "") => {
    const pruned = pathTokens(paths);
    const needed = pathTokens(required);
    if (pruned.length === 0) return;
    const prune = (value) => {
      if (isObject(value) && needed.every((path) => hasPath(value, path))) {
        pruned.forEach((path) => deletePath(value, path));
      }
      return value;
    };
    wrap(JSON, "parse", (target, owner, values) => prune(Reflect.apply(target, owner, values)));
    wrap(Response.prototype, "json", (target, owner, values) => Reflect.apply(target, owner, values).then(prune));
  });

  define("no-window-open-if nowoif prevent-window-open window.open-defuser", (pattern = "") => {
    const matches = matcher(pattern);
    wrap(window, "open", (target, owner, values) =>
      matches(String(values[0] ?? "")) ? null : Reflect.apply(target, owner, values),
    );
  });

  define("remove-attr ra", (text = "", selector = "", timing = "") => {
    const attributes = names(text);
    if (attributes.length === 0) return;
    const query = selector || attributes.map((name) => `[${CSS.escape(name)}]`).join(",");
    document.querySelector(query);
    watchElements(() => {
      for (const element of document.querySelectorAll(query)) {
        attributes.filter((name) => element.hasAttribute(name)).forEach((name) => element.removeAttribute(name));
      }
    }, timing);
  });

  define("remove-class rc", (text = "", selector = "", timing = "") => {
    const classes = names(text);
    if (classes.length === 0) return;
    const query = selector || classes.map((name) => `.${CSS.escape(name)}`).join(",");
    document.querySelector(query);
    watchElements(() => {
      for (const element of document.querySelectorAll(query)) {
        if (classes.some((name) => element.classList.contains(name))) element.classList.remove(...classes);
      }
    }, timing);
  });

  define("prevent-eval-if noeval-if", (pattern = "") => {
    const matches = matcher(pattern);
    wrap(window, "eval", (target, owner, values) =>
      matches(String(values[0])) ? undefined : Reflect.apply(target, owner, values),
    );
  });

  const applied = [];
  let unsupported = 0;
  entries.forEach(({ name, arguments: values }, index) => {
    const run = table.get(name.replace(/^ubo-/, "").replace(/\.js$/, ""));
    if (!run) {
      unsupported += 1;
      return;
    }
    try {
      run(...values);
      applied.push(index);
    } catch {
      unsupported += 1;
    }
  });
  return { applied, unsupported };
}
