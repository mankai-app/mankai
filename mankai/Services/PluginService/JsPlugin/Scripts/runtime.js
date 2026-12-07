const bridge = window.webkit.messageHandlers.DEFAULT_BRIDGE;
function post(method, params) {
  return bridge.postMessage({ method, params });
}

let configsJSON = "[]";
function getConfigs() {
  return JSON.parse(configsJSON);
}

class AuthError extends Error {
  name = "AuthError";
}

const app = Object.freeze({
  AuthError,
  fetch,
  getConfigs,
  getValue,
  setValue,
  removeValue,
  s2t,
  t2s,
  log,
});
const modules = new Map();
const prelude = `
const app = globalThis.__mankaiPluginRuntime.app;
const { fetch, getConfigs, getValue, setValue, removeValue, s2t, t2s } = app;
`;

function importModule(url) {
  if (document.baseURI !== "about:blank") return import(url);

  // WebKit's initial blank document needs an explicit base to resolve import().
  const base = document.createElement("base");
  base.href = "about:blank";
  const parent = document.head ?? document.documentElement;
  if (parent) parent.prepend(base);
  else document.append(base);

  try {
    return import(url);
  } finally {
    base.remove();
  }
}

async function loadModule(name, source) {
  const blob = new Blob([prelude, source], { type: "text/javascript" });
  const url = URL.createObjectURL(blob);
  try {
    const module = await importModule(url);
    if (typeof module.default !== "function") {
      throw new TypeError(
        'JavaScript callback "' + name + '" must default-export a function',
      );
    }
    return module.default;
  } finally {
    URL.revokeObjectURL(url);
  }
}

function moduleCallback(name, entry) {
  if (entry.callback) return entry.callback;

  const callback = loadModule(name, entry.source);
  entry.callback = callback;
  // Discard the source after loading it and keep it available for a failed import's retry.
  callback.then(
    () => {
      delete entry.source;
    },
    () => {
      delete entry.callback;
    },
  );
  return callback;
}

return {
  app,
  loadModules(sources, initialConfigsJSON) {
    configsJSON = initialConfigsJSON;
    for (const [name, source] of Object.entries(sources)) {
      const entry = { source };
      modules.set(name, entry);
      moduleCallback(name, entry);
    }
  },
  async invoke(name, argumentsJSON, currentConfigsJSON) {
    configsJSON = currentConfigsJSON;
    const entry = modules.get(name);
    if (!entry)
      throw new Error('JavaScript callback "' + name + '" is not defined');
    const callback = await moduleCallback(name, entry);
    try {
      const result = await callback(...JSON.parse(argumentsJSON));
      return name === "logout" || result === undefined ? {} : { value: result };
    } catch (error) {
      if (error?.name === "AuthError") return { signInRequired: true };
      throw error;
    }
  },
};
