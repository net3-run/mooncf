///|
async fn add_async(a : Int32, b : Int32) -> Int32 {
  @rt.pause()
  a + b
}

///|
test "rt run returns value" {
  let value = @rt.run(() => add_async(2, 3))
  assert_eq(value, 5)
}

///|
test "rt spawn and wait" {
  let events : Array[Int32] = []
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
async fn fail_async() -> Int32 {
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

///|
test "rt multiple tasks finish without infinite loop" {
  let ran : Array[Int32] = []
  let t1 = @rt.spawn(() => ran.push(1))
  let t2 = @rt.spawn(() => ran.push(2))
  let sum = @rt.run(() => {
    t1.wait()
    t2.wait()
    ran.length()
  })
  assert_eq(sum, 2)
  assert_eq(t1.is_ready(), true)
  assert_eq(t2.is_ready(), true)
}
