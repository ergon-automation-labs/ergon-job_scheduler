defmodule BotArmyJobScheduler.ParaExportTargetTest do
  @moduledoc """
  The GTD PARA export writes into an Obsidian vault that belongs to a person. On mini that
  is `/Users/abby/Documents/personal_os` (owner abby, mode 755) while the scheduler runs as
  `bot_army`, so the export failed on every run:

      PermissionError: [Errno 13] Permission denied: '.../personal_os/inbox/bot_army'

  The schedule was seeded without anyone asking whether this host could write the target,
  so the answer arrived hourly, in a traceback, forever. These tests pin the question the
  seed now asks — and pin that it is asked by trying, not by reading mode bits.
  """
  use ExUnit.Case, async: true

  alias BotArmyJobScheduler.ParaExportTarget

  @tag :tmp_dir
  test "a directory this user can write is writable", %{tmp_dir: dir} do
    assert ParaExportTarget.writable?(dir)
  end

  @tag :tmp_dir
  test "the probe leaves no file behind", %{tmp_dir: dir} do
    assert ParaExportTarget.writable?(dir)
    assert File.ls!(dir) == []
  end

  @tag :tmp_dir
  test "a directory this user cannot write is not writable", %{tmp_dir: dir} do
    read_only = Path.join(dir, "readonly")
    File.mkdir_p!(read_only)
    File.chmod!(read_only, 0o555)
    on_exit(fn -> File.chmod(read_only, 0o755) end)

    # Running as root would satisfy any permission check; this repo's bots do not.
    if System.get_env("USER") != "root" do
      refute ParaExportTarget.writable?(read_only)
    end
  end

  @tag :tmp_dir
  test "a vault directory that does not exist is not writable", %{tmp_dir: dir} do
    # This is mini's inbox/bot_army: the export would have to create it inside somebody
    # else's home. A missing path is not "fine, mkdir will handle it".
    refute ParaExportTarget.writable?(Path.join([dir, "no", "such", "vault"]))
  end

  test "nonsense is not writable rather than a crash" do
    refute ParaExportTarget.writable?(nil)
    refute ParaExportTarget.writable?("")
  end

  test "the root is PARA_SYNC_ROOT when set, the personal vault otherwise" do
    original = System.get_env("PARA_SYNC_ROOT")

    try do
      System.put_env("PARA_SYNC_ROOT", "/tmp/some-vault")
      assert ParaExportTarget.root() == "/tmp/some-vault"

      System.delete_env("PARA_SYNC_ROOT")
      assert ParaExportTarget.root() == "/Users/abby/Documents/personal_os"
    after
      if original,
        do: System.put_env("PARA_SYNC_ROOT", original),
        else: System.delete_env("PARA_SYNC_ROOT")
    end
  end

  test "the refusal names the path, the user, and the way out" do
    text = ParaExportTarget.refusal("/Users/abby/Documents/personal_os")

    assert text =~ "/Users/abby/Documents/personal_os"
    assert text =~ "not writable"
    assert text =~ "PARA_SYNC_ROOT"
    assert text =~ "JOB_SCHEDULER_ENABLE_GTD_PARA_EXPORT=false"
    # A refusal that cannot name where the job does run is a support ticket nobody can close.
    assert text =~ "com.botarmy.gtd_para_export"
  end
end
