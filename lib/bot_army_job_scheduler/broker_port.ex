defmodule BotArmyJobScheduler.BrokerPort do
  @moduledoc """
  The one place this bot decides which NATS broker its scheduled jobs talk to.

  Schedules are seeded by Salt as `nats request` lines and shelled out through
  `make` targets that take `NATS_PORT` / `PORT` as arguments, so this bot names the
  broker on the command line instead of resolving it through
  `BotArmyLibraryRuntime.NATS.Connection`. Four call sites used to spell the default
  themselves:

      System.get_env("PORT", System.get_env("NATS_PORT", "4222"))

  in three job runners, plus `BotArmyLibraryRuntime.ConfigLoader.get("NATS_PORT", "4222")`
  in `config/runtime.exs`. Four places to drift, and the default was the fleet's
  production broker.

  **The fallback is 4222 on purpose, and that is why it must not be quiet.** A scheduler
  that lands on the dev broker schedules jobs nothing ever runs — found 2026-09-12, when
  every scheduled companion reflection since the fleet moved to air had failed with
  `:no_responders` because this bot resolved 4223 while the fleet ran on 4222. So this is
  the one bot in the fleet whose unconfigured fallback is production rather than dev.
  Every other bot fails safe; this one fails *loudly*, through `warn_if_guessing/1`.

  A test run is a different question. It must not be able to reach the fleet's broker,
  so `port/0` answers 4223 under `Mix.env() == :test` no matter what the shell exports.
  """

  require Logger

  @fleet_port 4222
  @dev_port 4223

  @doc """
  The broker port for this bot's scheduled jobs.

  Reads `NATS_PORT` (config file first, then the environment) and falls back to
  #{@fleet_port} — see the moduledoc for why. In `:test` the answer is always
  #{@dev_port}.
  """
  @spec port() :: pos_integer()
  def port do
    if test_run?(), do: @dev_port, else: port_from(fn -> configured() end, :prod)
  end

  @doc """
  Resolves a port from `getter.()`.

  Split out from `port/0` so the four decisions (configured string, configured
  integer, absent, nonsense) are testable without a running release. `env` is there
  so a caller can say what it is: a release warns when it guesses, a test does not.
  """
  @spec port_from((-> term()), atom()) :: pos_integer()
  def port_from(getter, env \\ :prod) when is_function(getter, 0) do
    value = getter.()

    case coerce(value) do
      {:ok, port} -> port
      :error -> warn_if_guessing(value, env)
    end
  end

  defp coerce(nil), do: :error
  defp coerce(port) when is_integer(port), do: in_range(port)

  defp coerce(port) when is_binary(port) do
    case Integer.parse(port) do
      {n, ""} -> in_range(n)
      _ -> :error
    end
  end

  defp coerce(_other), do: :error

  defp in_range(port) when port > 0 and port < 65_536, do: {:ok, port}
  defp in_range(_port), do: :error

  @doc "The fleet's production broker port. Named, because it is the fallback here."
  @spec fleet_port() :: 4222
  def fleet_port, do: @fleet_port

  defp configured do
    if Code.ensure_loaded?(BotArmyLibraryRuntime.ConfigLoader) do
      BotArmyLibraryRuntime.ConfigLoader.get("NATS_PORT")
    else
      System.get_env("NATS_PORT")
    end
  end

  defp warn_if_guessing(reason, env) do
    if env != :test do
      Logger.warning(
        "[job_scheduler] NATS_PORT #{describe(reason)}; falling back to the FLEET " <>
          "broker #{@fleet_port}. Scheduled jobs will run against production. Set NATS_PORT " <>
          "in the generated config (/etc/bot_army/job_scheduler.config.exs) or in the plist."
      )
    end

    @fleet_port
  end

  defp describe(nil), do: "is not configured"
  defp describe(value), do: "is #{inspect(value)}, which is not a port"

  # Same expression `BotArmyLibraryRuntime.NATS.BrokerGuard` uses, and for the same
  # reason: a compile-time `@build_env` is not a fact about the process that is
  # running, and a release has no Mix to ask.
  defp test_run? do
    Code.ensure_loaded?(Mix) and Mix.env() == :test
  end
end
