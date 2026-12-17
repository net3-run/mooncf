///|
/// Minimal single-threaded MoonBit async runtime for wasm-gc.
///
/// Host I/O is expected to be synchronous-looking through JSPI. This runtime
/// supplies `run`, `spawn`, `yield` and `Task::wait`, so library APIs can be
/// written as ordinary `async fn` and composed on the MoonBit side.

///|
pub enum SuspendResult {
  Continue
  Cancelled
}

///|
priv enum CoroState {
  Done
  Running
  Suspended((SuspendResult) -> Unit)
}

///|
priv struct Coroutine {
  mut state : CoroState
  waiters : Array[Coroutine]
}

///|
priv struct Scheduler {
  mut current : Coroutine?
  queue : Array[Coroutine]
  mut next_id : Int
}

///|
let scheduler : Scheduler = { current: None, queue: [], next_id: 0 }

///|
async fn[T] async_suspend(
  cb : ((T) -> Unit) -> Unit,
) -> T noraise + nocancel = "%async.suspend"

///|
fn run_raw(f : async () -> Unit noraise + nocancel) = "%async.run"

///|
async fn[X] capture_cancellation(
  f : async () -> X,
  handler~ : async () -> X nocancel,
) -> X nocancel = "%async.capture_cancellation"

///|
priv struct TaskState[X] {
  mut ready : Bool
  mut value : X?
  mut error : Error?
  waiters : Array[Coroutine]
}

///|
pub struct Task[X] {
  priv state : TaskState[X]
}

///|
fn Coroutine::wake(self : Coroutine) -> Unit {
  match self.state {
    Suspended(_) => scheduler.queue.push(self)
    _ => ()
  }
}

///|
pub async fn pause() -> Unit noraise {
  let result : SuspendResult = async_suspend() <| cont => {
    match scheduler.current {
      Some(coro) => {
        coro.state = Suspended(cont)
        scheduler.queue.push(coro)
      }
      None => cont(Cancelled)
    }
  }
  match result {
    Continue => ()
    Cancelled => ()
  }
}

///|
pub fn spawn(f : async () -> Unit) -> Task[Unit] {
  spawn_task(() => {
    f()
  })
}

///|
pub fn[X] spawn_task(f : async () -> X raise) -> Task[X] {
  scheduler.next_id += 1
  let state : TaskState[X] = {
    ready: false,
    value: None,
    error: None,
    waiters: [],
  }
  let coro : Coroutine = {
    state: Running,
    waiters: [],
  }
  fn finalize() {
    state.ready = true
    let waiters = state.waiters.copy()
    state.waiters.clear()
    for waiter in waiters {
      waiter.wake()
    }
    coro.state = Done
    let downstream = coro.waiters.copy()
    coro.waiters.clear()
    for waiter in downstream {
      waiter.wake()
    }
  }
  fn run(_ : SuspendResult) {
    run_raw(() => {
      let wrapped : async () -> Unit = () => {
        try {
          let value = f()
          state.value = Some(value)
        } catch {
          err => state.error = Some(err)
        }
      }
      try capture_cancellation(wrapped, handler=() => ()) catch {
        err => state.error = Some(err)
      } noraise {
        _ => finalize()
      }
    })
  }
  coro.state = Suspended(run)
  scheduler.queue.push(coro)
  { state, }
}

///|
pub fn[X] Task::is_ready(self : Task[X]) -> Bool {
  self.state.ready
}

///|
pub async fn[X] Task::wait(self : Task[X]) -> X raise {
  if !self.state.ready {
    match scheduler.current {
      Some(current) => {
        self.state.waiters.push(current)
        let _ : SuspendResult = async_suspend() <| cont => {
          current.state = Suspended(cont)
        }
        ()
      }
      None => ()
    }
  }
  match self.state.error {
    Some(err) => raise err
    None =>
      match self.state.value {
        Some(value) => value
        None => abort("async task completed without value")
      }
  }
}

///|
pub fn schedule_once() -> Bool {
  if scheduler.queue.is_empty() {
    return false
  }
  let coro = scheduler.queue.remove(0)
  match coro.state {
    Suspended(cont) => {
      let previous = scheduler.current
      scheduler.current = Some(coro)
      coro.state = Running
      cont(Continue)
      scheduler.current = previous
      true
    }
    Done => {
      scheduler.queue.push(coro)
      true
    }
    Running => {
      scheduler.queue.push(coro)
      true
    }
  }
}

///|
pub fn run_scheduler() -> Unit {
  while schedule_once() {
    ()
  }
}

///|
pub fn[X] run(f : async () -> X) -> X raise {
  let task = spawn_task(f)
  run_scheduler()
  if !task.state.ready {
    abort("async root task did not complete")
  }
  match task.state.error {
    Some(err) => raise err
    None =>
      match task.state.value {
        Some(value) => value
        None => abort("async root task completed without value")
      }
  }
}

///|
pub fn[X] run_noraise(f : async () -> X) -> X {
  try run(f) catch {
    err => abort("uncaught error from @rt.run: " + err.to_string())
  }
}
