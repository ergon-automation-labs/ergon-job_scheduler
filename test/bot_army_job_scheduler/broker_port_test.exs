defmodule BotArmyJobScheduler.BrokerPortTest do
  use ExUnit.Case, async: true

  alias BotArmyJobScheduler.BrokerPort

  # These tests are about the decision, not the shell: `port_from/2` takes the getter, so
  # no `System.put_env/2` and no cleanup race with other test files.

  describe "port_from/2 — a configured value is used as given" do
    test "a string port" do
      assert BrokerPort.port_from(fn -> "4223" end) == 4223
    end

    test "an integer port, because the generated config file is hand-editable" do
      # `String.to_integer/1` on this raised at boot before: the runtime config read
      # whatever the file held.
      assert BrokerPort.port_from(fn -> 4223 end) == 4223
    end

    test "the fleet port, when that is what the deployment says" do
      assert BrokerPort.port_from(fn -> "4222" end) == 4222
    end
  end

  describe "port_from/2 — guessing falls back to the fleet broker" do
    test "an absent value falls forward to 4222, not back to the dev broker" do
      # Deliberate and documented: a scheduler on 4223 schedules jobs nothing runs
      # (2026-09-12, every scheduled companion reflection failed with :no_responders).
      assert BrokerPort.port_from(fn -> nil end) == 4222
    end

    test "nonsense falls forward too, instead of crashing the release at boot" do
      assert BrokerPort.port_from(fn -> "not-a-port" end) == 4222
      assert BrokerPort.port_from(fn -> "70000" end) == 4222
      assert BrokerPort.port_from(fn -> 0 end) == 4222
      assert BrokerPort.port_from(fn -> :nats end) == 4222
    end

    test "a guessing release says so, naming the fallback and the file that should hold the key" do
      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert BrokerPort.port_from(fn -> nil end, :prod) == 4222
          assert BrokerPort.port_from(fn -> "junk" end, :prod) == 4222
        end)

      assert log =~ "NATS_PORT is not configured"
      assert log =~ "falling back to the FLEET broker 4222"
      assert log =~ "job_scheduler.config.exs"
      assert log =~ "not a port"
    end

    test "a test run does not warn, because it is not guessing" do
      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert BrokerPort.port_from(fn -> nil end, :test) == 4222
        end)

      refute log =~ "FLEET broker"
    end
  end

  describe "port/0 — a test run never names the fleet broker" do
    test "answers the dev port even when the shell exports NATS_PORT=4222" do
      # The bot's :prod fallback is 4222, so this is the one place in the fleet where a
      # stray export in the operator's shell would reach the suite unopposed.
      previous = System.get_env("NATS_PORT")
      System.put_env("NATS_PORT", "4222")

      try do
        assert BrokerPort.port() == 4223
      after
        if previous,
          do: System.put_env("NATS_PORT", previous),
          else: System.delete_env("NATS_PORT")
      end
    end
  end
end
