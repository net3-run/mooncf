///|
/// Imported async host fetch. The host wraps this with WebAssembly.Suspending
/// and calls the exported entry point through WebAssembly.promising.
fn host_fetch(path : String) -> String = "env" "fetch"

///|
pub fn summarize(path : String) -> String {
  let body = host_fetch(path)
  let size = body.length()
  let preview = body.clamped_view(start=0, end=32).to_owned()
  "moonbit-fetched(" + preview + ") size=" + size.to_string()
}
