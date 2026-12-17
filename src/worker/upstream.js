const STATUS_NOT_FOUND = 404,
  DEFAULT_DELAY_MS = 200,
  DEFAULT_TEXT = "upstream ok";

export default {
  async fetch(request) {
    const url = new URL(request.url);
    if (url.pathname !== "/delay") {
      return Response.json({ error: "not_found" }, { status: STATUS_NOT_FOUND });
    }
    const ms = Number(url.searchParams.get("ms") ?? DEFAULT_DELAY_MS),
      body = url.searchParams.get("text") ?? DEFAULT_TEXT;
    await scheduler.wait(ms);
    return new Response(body, {
      headers: { "content-type": "text/plain; charset=utf-8" },
    });
  },
};
