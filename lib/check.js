export const STATUS_OK = 200,
  STATUS_NOT_FOUND = 404,
  STATUS_METHOD_NOT_ALLOWED = 405,
  errorMessage = (error) => String(error?.message ?? error),
  assert = (condition, message) => {
    if (!condition) throw new Error(message);
  },
  assertEqual = (actual, expected, label) => {
    if (actual !== expected) {
      throw new Error(
        label + " expected " + JSON.stringify(expected) + " got " + JSON.stringify(actual),
      );
    }
  },
  assertIncludes = (actual, expected, label) => {
    if (!actual.includes(expected)) {
      throw new Error(
        label + " expected to include " + JSON.stringify(expected) + ", got " + JSON.stringify(actual),
      );
    }
  },
  toQuery = (pair_li) => pair_li.map(([k, v]) => k + "=" + encodeURIComponent(v)).join("&"),
  requestJson = async (base, path, init) => {
    const response = await fetch(base + path, init),
      content_type = response.headers.get("content-type") ?? "",
      body = content_type.includes("application/json")
        ? await response.json()
        : await response.text();
    return { response, body };
  },
  requestOk = async (base, path, init) => {
    const { response, body } = await requestJson(base, path, init);
    if (response.status !== STATUS_OK) {
      throw new Error("HTTP " + response.status + " " + JSON.stringify(body));
    }
    return body;
  },
  retry = async (fn, attempts = 1, delay_ms = 0) => {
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
  },
  waitFor = async (fn, attempts = 100, delay_ms = 100) => {
    for (let attempt = 0; attempt < attempts; ++attempt) {
      try {
        if (await fn()) return true;
      } catch {}
      if (attempt + 1 < attempts) await Bun.sleep(delay_ms);
    }
    return false;
  };
