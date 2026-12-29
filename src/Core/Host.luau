--!strict
-- The real host: the only file that reads the pleamar globals.
-- Features receive it as a parameter (tests pass a fake one).

return {
    sys = sys,
    stream = stream,
    on = on,
    after = after,
    every = every,
    cancel = cancel,
    fact = fact,
    text = text,
    model = model,
    log = log,
    focus = focus,
    signal = emit,
    tr = tr,
    run = run,
    spawn = spawn,
    kill = kill,
    now = os.time,
    date = os.date,
    mouse = mouse,
}
