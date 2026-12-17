///|
async fn add_async(a : Int, b : Int) -> Int {
  let result = a + b
  result
}

///|
test "rt run returns value" {
  let value = @rt.run(() => add_async(2, 3))
  assert_eq(value, 5)
}

///|
test "rt spawn and wait" {
  let events : Array[Int] = []
  let task = @rt.spawn_task(() => {
    events.push(1)
    @rt.pause()
    events.push(3)
    42
  })
  let value = @rt.run(() => {
    events.push(0)
    let v = task.wait()
    events.push(4)
    v
  })
  assert_eq(value, 42)
  assert_eq(events, [1, 0, 3, 4])
}

///|
async fn fail_async() -> Int raise {
  @rt.pause()
  raise Failure::Failure("boom")
}

///|
test "rt propagates task error" {
  let mut caught = ""
  try {
    let _ = @rt.run(() => {
      let task = @rt.spawn_task(() => fail_async())
      task.wait()
    })
    caught = "none"
  } catch {
    err => caught = err.to_string()
  }
  if !caught.contains("boom") {
    fail("expected boom error, got " + caught)
  }
}
