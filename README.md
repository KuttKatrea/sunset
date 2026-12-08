# Sunset shimmer: Shim-tools for Windows

## Rationale

Consider an *nix environment.

You have installed an application by extracting files in some path, (e.g.
`/opt/myapp/`, where the actual binary is `/opt/myapp/bin/myapp`).

You want to be able to call that binary from anywhere (a terminal or any other
applications), so you need to have that binary accessible in the `PATH`.

For that, you can use one of the following options:

- Add the `bin` application directory to the PATH with:

	```sh
	export PATH=/opt/myapp/bin/:$PATH
	```

- Create a symbolic link in an existing directory already in the `PATH` (e.g.
  `/usr/local/bin`). The created symbolic link could be considered a *shim*.

	```sh
	ln -s /opt/myapp/bin/myapp /usr/local/bin/myapp
	```

	(This may not work if myapp requires some resources relative to the
	executable, and it doesn't verify if it's a symlink)

- Create a shell script in a directory already included in the `PATH` (e.g.
  `/usr/local/bin/`) with the following content:

	```shell
	#!/bin/sh
	exec /opt/myapp/bin/myapp "$@"
	```

	And give it execution permissions:

	```shell
	chmod +x /usr/local/bin/myapp
	```

The last option is a *launcher script* that will replace the script call with
the myapp execution mantaining the reference to the real path it lives on,
preventing the second option possible issues, and the execution being
transparent to any caller.

This technique can be used also to create aliases with predefined arguments to
the `myapp` call with the content:

```shell
#!/bin/sh
exec /opt/myapp/bin/myapp --some-parameter "$@"
```

Or even to set some environment variables by default:

```shell
#!/bin/sh
export MYAPP_ENV_VAR="some-value"
exec /opt/myapp/bin/myapp --some-parameter "$@"
```

### Windows alternatives

If we are working in a Windows environment, under similar circumstances where we
have an application files extracted in a directory (e.g. `C:\Apps\myapp\` with
the executable actually being `C:\Apps\myapp\myapp.exe`), and we want myapp.exe
to be able to be invoked in any other program, we can try the same options than
in *nix:

- Add the the `C:\Apps\myapp\` directory to the `PATH`

	```bat
	set PATH=C:\Apps\myapp\;%PATH%
	```

	The downside of this option, is that in windows is common to have libraries
	(DLLs) along the executable, so by adding the `C:\Apps\myapp\` directory to
	the `PATH`, we may also be adding all the dll libraries and other executables
	to the `PATH` as well, leaving it dirty.

- Create a directory for binaries, add it to the `PATH` and create symbolic
  links in that directory.

	```bat
	mkdir C:\bin
	set PATH=C:\bin;%PATH%
	mklink C:\bin\myapp C:\Apps\myapp\myapp.exe
	```

	The downside of this alternative, is the same as the second alternative in
	*nix: if the application tries to load resources from the directory the
	application is in, it may try to load them from `C:\bin` instead of
	`C:\Apps\myapp\`. In Windows this is more common than in *nix. Also, In
	Windows you need Administrator rights to be able to create symbolic links.

- Create a launcher script.

	```bat
	@echo off
	start "" "C:\Apps\myapp\myapp.exe" %*
	```

	This is the more common alternative used in Windows, similar to the third
	option for *nix, and traditionally using batch files (`.bat`) but also
	possible to use other types like Powershell scripts (`.ps1`) or even python
	ones (`.py`).

	Windows has an environment variable `PATHEXT` that defines which extensions
	are considered "programs" that can be run from a terminal, or "Run as..."
	commands (more specifically, that can be executed by the ShellExec call).

	But, even if these scripts can be called by other programs by using the
	ShellExecute system call, they don't behave themselves the same way as in
	*unix: the process is not replaced, `myapp` is launched as another process,
	and the launcher script just ends. Also, if the caller application doesn't use
	ShellExec but CreateProcess instead, they can't be called (CreateProcess
	requires a real executable).

	So, for maximum compatibility, in Windows it's better to have **real**
	executables instead of *launcher scripts*.

## Enter Sunset

Sunset helps you create *shims*.

*Shims* are executables that proxy execution, I/O and signals to another
executable, waiting for it to finish execution and returning the same return
code.

With this behaviour, it mimics more precisely what a launcher script in *nix
does.

The *shims* that Sunset creates, read a file named the same as the shim, but
with the `.shim` extension and executes the target executable based on the
description on that file. The shim locates that descriptor by taking its **own**
path and replacing the `.exe` extension with `.shim`, so the descriptor must
live alongside the shim executable.

At runtime a shim does more than just launch the target:

- It runs the target as a **real child process** (not via `ShellExecute`), so it
  works with `CreateProcess`-style callers, and it propagates the child's **exit
  code** to its own caller.
- It runs as a **hard link** to the `shim.exe`/`shimw.exe` engine rather than a
  copy. That is what lets an existing shim be *upgraded* cheaply (see `upgrade`
  / `upgrade-all`): the shim in the shims directory is a hard link to the
  engine, and upgrading just re-points that link at a newer engine without
  touching the descriptor.
- For **GUI** targets it can run as `shimw.exe` (a windows-subsystem binary, no
  console window) instead of `shim.exe`; the `gui` field of the descriptor
  selects which engine a shim is hard-linked to.

### The shim descriptor

The *shim descriptor file* (a `.shim` file) is a TOML document. Its minimal form
is:

~~~toml
path = 'C:\Apps\myapp\myapp.exe'
args = [
	'arg1',
	'arg2'
]
~~~

The full schema (defaults are shown in parentheses):

|        Key        |     Type     |   Default    |                                               Description                                               |
| ----------------- | ------------ | ------------ | ------------------------------------------------------------------------------------------------------- |
| `path`            | string       | *(required)* | Target executable. May be a bare name; then it is resolved against the caller's `PATH`.                 |
| `args`            | array of str | `[]`         | Predefined arguments passed to the target *before* any arguments given on the shim's command line.      |
| `env`             | array of tbl | `[]`         | Environment manipulations applied for the target, see below.                                            |
| `gui`             | bool         | `false`      | Use the GUI engine (`shimw.exe`) instead of the console engine (`shim.exe`).                            |
| `hidden`          | bool         | `false`      | Launch with `CREATE_NO_WINDOW` and null stdin/stdout/stderr (no console window).                        |
| `wait`            | bool         | `true`       | Wait for the child to finish and propagate its exit code. `false` returns immediately with exit code 0. |
| `env_expand_path` | bool         | `false`      | Expand `%VAR%` references in `path`.                                                                    |
| `env_expand_args` | bool         | `false`      | Expand `%VAR%` references in `args`.                                                                    |

Each `env` item is a table:

|     Key     |  Type  |   Default    |                                 Description                                  |
| ----------- | ------ | ------------ | ---------------------------------------------------------------------------- |
| `var`       | string | *(required)* | The environment variable name.                                               |
| `action`    | string | `set`        | One of `set`, `clear`, `append`, `prepend`.                                  |
| `value`     | string | `""`         | The value used by the action.                                                |
| `separator` | string | `""`         | Separator used by `append`/`prepend` between the existing value and `value`. |

Actions:

- `set` — set `var` to `value`.
- `clear` — remove `var`.
- `append` — set `var` to `<current><separator><value>`.
- `prepend` — set `var` to `<value><separator><current>`.

The resulting behavior is what the *nix launcher-script tricks achieve — aliases
with predefined arguments and/or default environment variables — but as **real
executables** that work for any caller. For completeness, an environment
variable named `SUNSET_PWD` is exported to the child process set to the shim
caller's current working directory.

A full example:

~~~toml
path = 'C:\Apps\myapp\myapp.exe'
args = [
	'--some-parameter'
]
gui = true
hidden = false
wait = true
env = [
	{ var = 'MYAPP_ENV_VAR', action = 'set', value = 'some-value' },
	{ var = 'PATH', action = 'prepend', value = 'C:\Apps\myapp\bin', separator = ';' }
]
env_expand_args = true
~~~

### CLI arguments vs. descriptor arguments

The `args` in the descriptor are prepended, not substituted: the target is
invoked as `path args... <anything passed on the shim's command line>`. This is
what makes the shim a drop-in *alias with predefined arguments* — callers keep
passing their own arguments and the predefined ones are simply applied first.

## Installation

### Prebuilt releases

Download the Windows `.zip` archive for your architecture from [GitHub Releases](https://github.com/KuttKatrea/sunset/releases) (`sunset-<version>-x86_64-pc-windows-msvc.zip` or `sunset-<version>-aarch64-pc-windows-msvc.zip`) and extract `sunset.exe`, `shim.exe` and `shimw.exe` to a directory that's convenient for you (not necessarily on the `PATH`). `sunset.exe` finds `shim.exe`/`shimw.exe` by looking in **its own directory**, so keep the three together. The binaries are built with a statically linked C runtime (`+crt-static`) and carry no external runtime dependencies.

#### Using `mise`

[`mise`](https://mise.jdx.dev/) can install the release archive directly via its GitHub backend, keeping all three executables together in the same directory:

```sh
mise use -g github:KuttKatrea/sunset
```

#### Using `bin`

[`bin`](https://github.com/marcosnils/bin) installs a single executable per command, so install all three executables from the release zip into the same directory (replace `x86_64` with `aarch64` on Windows ARM64):

```sh
bin install https://github.com/KuttKatrea/sunset C:\path\to\sunset\sunset.exe -n "*x86_64-pc-windows-msvc.zip/sunset.exe"
bin install https://github.com/KuttKatrea/sunset C:\path\to\sunset\shim.exe -n "*x86_64-pc-windows-msvc.zip/shim.exe"
bin install https://github.com/KuttKatrea/sunset C:\path\to\sunset\shimw.exe -n "*x86_64-pc-windows-msvc.zip/shimw.exe"
```

### Initializing your environment

Execute `sunset init` to configure your environment.

This will:

- Create the `%LOCALAPPDATA%\sunset\shims` directory (shims live here),
- Write the `SUNSET_SHIMS_PATH` environment variable to `HKCU\Environment`
  pointing at that directory, and
- Add that directory to the `PATH` environment variable.

You can override the shims directory with the `--shims-path` option or the
`SUNSET_SHIMS_PATH` environment variable:

```bat
sunset init --shims-path C:\sunset\shims
```

Note that `init` sets *both* `SUNSET_SHIMS_PATH` and `PATH`. Shims resolve their
directory through `SUNSET_SHIMS_PATH`, so if you manage them yourself, that
variable must be present. Because environment changes are written to the
registry, **restart your terminals (or the machine)** so the new variables take
effect.

To build the executables from source, you need a Rust toolchain new enough for
the 2024 edition (the workspace pins Rust `1.90.0` via `mise.toml`):

```sh
cargo build --release      # produces target/release/sunset.exe, shim.exe, shimw.exe
# or, to install the binaries onto your PATH:
cargo install --path .
```

With `mise` installed, the equivalent tasks are `mise run build` and `mise run
install` (plus `mise run format` / `mise run fix`).

## Usage

Executing

```bat
sunset shim C:\Apps\myapp\myapp.exe
```

creates a shim in `%LOCALAPPDATA%\sunset\shims\myapp.exe` that will execute
`C:\Apps\myapp\myapp.exe` by loading the descriptor at
`%LOCALAPPDATA%\sunset\shims\myapp.shim`.

The target path may be a bare name; in that case it is resolved against the
caller's `PATH`.

The `shim` subcommand flags:

|            Flag            |                                        Description                                        |
| -------------------------- | ----------------------------------------------------------------------------------------- |
| `--shim-name <NAME>`       | Name of the created shim (and descriptor). Defaults to the target's file stem.            |
| `--gui` / `--no-gui`       | Use the GUI engine (`shimw.exe`) / the console engine. Default: console.                  |
| `--hidden` / `--no-hidden` | Launch without a console window (and null I/O) / with a console. Default: with a console. |
| `--wait` / `--no-wait`     | Wait for the child and propagate its exit code / return immediately. Default: wait.       |

Additional arguments after the target path become the predefined `args`:

```bat
sunset shim --shim-name myapp-fast C:\Apps\myapp\myapp.exe --fast --cache
```
### Windows vs Console applications

**Windows vs Console applications**

Windows executables declare a subsystem that influences how they interact with a
console. A **console application** normally attaches to the caller's console or
gets a new one; a **Windows application** does not automatically get a console.
Either kind can still display windows or use standard streams.

Sunset provides two shim engines:

- `shim.exe` is a console application and is the default. Use it for
  command-line tools that need terminal input or output.
- `shimw.exe` is a Windows application. Use `--gui` when creating a shim for a
  desktop application to avoid a console window for the shim itself.

The shim's subsystem does not change the target's subsystem. For example, a
console target launched by a GUI shim may still create a console. The separate
`--hidden` option launches the target with `CREATE_NO_WINDOW` and disconnects
its standard input, output, and error; it does not hide a GUI application's
windows. See the following section for details on `--gui`, `--hidden`, and
`--wait`.

### When to use `--gui`, `--hidden`, and `--wait`

These three flags are independent switches; combine them to match how the target
program behaves. Each one defaults to the *console* behavior, so you only pass a
flag when you want to deviate.

- `--gui` — target is a **Windows GUI application** (it draws on the desktop and
  has no command-line interface you interact with). Sunset links the shim to the
  windows-subsystem engine (`shimw.exe`), which has no console window of its own,
  instead of the console engine (`shim.exe`). Use `--gui` for any program that is
  *not* meant to run inside a terminal. Use `--no-gui` (the default) for
  console/CLI tools.

- `--hidden` (with `CREATE_NO_WINDOW` and null stdin/stdout/stderr) — the
  program should **start without popping up a console window**. Use it together
  with `--gui` when a GUI tool would otherwise also flash a terminal window on
  launch, or when the program is meant to run in the background. Use
  `--no-hidden` (the default) when you *want* the console window (typical for
  CLI tools you run from a terminal).

- `--wait` — **wait for the child to finish and propagate its exit code** to
  your own caller. This is the default: keep it for anything whose success or
  failure you need to observe (scripts, other programs that call the shim). Use
  `--no-wait` to *fire and forget*: the shim returns immediately with exit code
  0 and lets the target keep running on its own (e.g. a long-lived daemon or a
  GUI app you don't care about waiting for).

Quick guide:

|                      Target kind                      |           Flags            |           Equivalence            |
| ----------------------------------------------------- | -------------------------- | -------------------------------- |
| CLI tool run from a terminal                          | None                       | `--no-gui --no-hidden --wait`    |
|                                                       | `--no-wait`                | `--no-gui --no-hidden --no-wait` |
|                                                       | `--hidden`                 | `--no-gui --hidden --wait`       |
|                                                       | `--hidden --no-wait`       | `--no-gui --hidden --no-wait`    |
| GUI app called from a script that needs its exit code | `--gui`                    | `--gui --no-hidden --wait`       |
|                                                       | `--gui --no-wait`          | `--gui --no-hidden --no-wait`    |
|                                                       | `--gui --hidden --wait`    | `--gui --hidden --wait`          |
| Background/daemon process you don't wait for          | `--gui --hidden --no-wait` | `--gui --hidden --no-wait`       |

### Commands

|                                 Command                                  |                                   Description                                   |
| ------------------------------------------------------------------------ | ------------------------------------------------------------------------------- |
| `sunset init [--shims-path <PATH>]`                                      | Create the shims directory, set `SUNSET_SHIMS_PATH`, add it to `PATH`.          |
| `sunset shim <path> [args]... [--shim-name] [--gui] [--hidden] [--wait]` | Create a shim (and descriptor) for a target.                                    |
| `sunset path [<name>]`                                                   | Print the shims directory (when no name) or the path to a descriptor.           |
| `sunset info <name>`                                                     | Print the content of a descriptor file.                                         |
| `sunset remove [<name>]`                                                 | Remove a shim's descriptor and its executable.                                  |
| `sunset upgrade [<name>]`                                                | Re-point a shim's executable hard link at the current engine.                   |
| `sunset upgrade-all`                                                     | Upgrade the engine for every existing shim (e.g. after updating Sunset itself). |
| `sunset list`                                                            | List the available shims by name.                                               |

## Prior art

Other known shim tools, that don't support advanced features as environment
variables, or GUI applications.

- https://github.com/ScoopInstaller/Shim
- https://github.com/71/scoop-better-shimexe/tree/master

## Naming

Sunset is named on a popular character of a equestrian cartoon and toy line.
