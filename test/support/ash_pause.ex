defmodule Tengu.AshPause do
  @moduledoc """
  Test helper: pause a process at an Ash telemetry event, to replay a chosen
  interleaving of concurrent requests against the real code.

  `run_paused/3` starts `fun` in a new process that blocks the first time it
  emits `[:ash, :accounts, kind, phase]` for `action`, and returns its pid once
  it is blocked. `resume/1` lets it continue and returns `fun`'s result.

  `:start` fires before the action opens its transaction. `:stop` fires when
  the action has finished, inside any transaction an enclosing action holds.
  """
  import ExUnit.Assertions
  import ExUnit.Callbacks, only: [on_exit: 1]

  def run_paused(fun, {kind, phase, action}) do
    test = self()
    pid = spawn_link(fn -> receive(do: (:start -> send(test, {:result, self(), fun.()}))) end)
    id = "ash-pause-#{inspect(pid)}-#{kind}-#{phase}-#{action}"

    :telemetry.attach(
      id,
      [:ash, :accounts, kind, phase],
      fn _event, _measurements, meta, _ ->
        meta = if is_function(meta, 0), do: meta.(), else: meta

        if self() == pid and meta[:action] == action and Process.get(id) == nil do
          Process.put(id, true)
          send(test, {:paused, pid})
          receive do: (:go -> :ok)
        end
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)
    send(pid, :start)
    assert_receive {:paused, ^pid}, 5_000
    pid
  end

  def resume(pid) do
    send(pid, :go)
    assert_receive {:result, ^pid, result}, 10_000
    result
  end
end
