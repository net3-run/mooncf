export const assert = (condition, message) => {
  if (!condition) throw new Error(message);
};

export const assertEqual = (actual, expected, label) => {
  if (actual !== expected) {
    throw new Error(
      label + " expected " + JSON.stringify(expected) + " got " + JSON.stringify(actual),
    );
  }
};

export const requestJson = async (base, path, init) => {
  const response = await fetch(base + path, init),
    content_type = response.headers.get("content-type") ?? "",
    body = content_type.includes("application/json")
      ? await response.json()
      : await response.text();
  return { response, body };
};

export const retry = async (fn, attempts = 1, delay_ms = 0) => {
  let last_error;
  for (let attempt = 0; attempt < attempts; ++attempt) {
    try {
      return await fn();
    } catch (error) {
      last_error = error;
      if (attempt + 1 < attempts) await Bun.sleep(delay_ms);
    }
  }
  throw last_error;
};

export const waitFor = async (fn, attempts = 100, delay_ms = 100) => {
  for (let attempt = 0; attempt < attempts; ++attempt) {
    try {
      if (await fn()) return true;
    } catch {}
    if (attempt + 1 < attempts) await Bun.sleep(delay_ms);
  }
  return false;
};
