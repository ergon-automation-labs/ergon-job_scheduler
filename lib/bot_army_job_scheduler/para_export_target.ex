defmodule BotArmyJobScheduler.ParaExportTarget do
  @moduledoc """
  Whether this host can actually write the PARA export's target.

  `make gtd-para-export` writes markdown into an Obsidian vault. That vault is a person's
  directory, not the bot's: on mini it is `/Users/abby/Documents/personal_os`, owned by
  `abby` with mode 755, and the scheduler runs as `bot_army`. Every hourly run therefore
  ended in

      PermissionError: [Errno 13] Permission denied:
        '/Users/abby/Documents/personal_os/inbox/bot_army'

  — 3,596 failures in the scheduler's previous life and 9,711 log lines in `job_scheduler.log`
  by 2026-12-15, none of which told anyone anything they could act on, because the schedule
  was seeded without asking whether this host could write the path at all.

  So the seed asks first, and a schedule whose target this host cannot write is not created
  (or, if it already exists from an earlier boot, is paused rather than left failing).

  The probe writes a dot-file and removes it. Checking mode bits and ownership would be a
  guess about ACLs and mount options; creating the file is the question itself.
  """

  @default_root "/Users/abby/Documents/personal_os"
  @probe_name ".bot_army_write_probe"

  @doc "The vault this host would export into (PARA_SYNC_ROOT, else the default)."
  @spec root() :: String.t()
  def root, do: System.get_env("PARA_SYNC_ROOT", @default_root)

  @doc """
  True when a file can be created in `root`.

  A missing directory is not writable: the export would have to create it inside somebody
  else's home, which is the case that fails. `File.write/2` answers that without a guess.
  """
  @spec writable?(String.t()) :: boolean()
  def writable?(root) when is_binary(root) and root != "" do
    probe = Path.join(root, @probe_name)

    case File.write(probe, "") do
      :ok ->
        File.rm(probe)
        true

      {:error, _reason} ->
        false
    end
  end

  def writable?(_), do: false

  @doc """
  One sentence an operator can act on: whose path it is, and who the bot is.
  """
  @spec refusal(String.t()) :: String.t()
  def refusal(root) do
    user =
      case System.get_env("USER") do
        nil -> "this user"
        "" -> "this user"
        name -> name
      end

    "PARA_SYNC_ROOT #{root} is not writable by #{user}: the vault belongs to a person, and " <>
      "the export only means something on the machine that owns it. It runs on air as the " <>
      "launchd job com.botarmy.gtd_para_export (bot_army_infra salt/air/gtd_para_export.sls), " <>
      "as the vault's owner and against the live tree. Here, either point PARA_SYNC_ROOT at a " <>
      "vault this host can write, or set JOB_SCHEDULER_ENABLE_GTD_PARA_EXPORT=false."
  end
end
