# Fjord

## fjord catalog

`scripts/compose.sh` renders the files a project needs to be published in a
[fjord](https://fjord.daemonless.io/) app catalog. It is a second pass after
`scripts/update.sh`: it reads the same keywords plus a `fjord/` directory, and
writes into the project's working directory:

| File | Written from |
| --- | --- |
| `compose.yaml` | keywords, via `yq` |
| `.daemonless/config.yaml` | `cit:` added when missing |
| `.daemonless/logo.{svg,png}` | `fjord/icon.{svg,png}` |
| `.daemonless/appjail/*` | `template/fjord/appjail/` + `fjord/appjail/` |

`compose.yaml` is an artifact, not a maintained file: the keywords are the
source of truth, exactly as with `README.md` or `Makejail`.

### How to use it

```console
$ ./scripts/update.sh flatnotes
$ ./scripts/compose.sh flatnotes
```

Order matters. `update.sh` overwrites `.daemonless/config.yaml`, which drops the
`cit:` block `compose.sh` adds; run `compose.sh` last.

If no project is specified, every project having a `fjord/` directory is
processed. Projects marked `broken` or `is_appjail` are always skipped.

Requirements:

* `textproc/go-yq`.
* `wrkdir/<project>/.daemonless/config.yaml` must exist, i.e. `update.sh` ran.

The image reference is `ghcr.io/appjail-makejails/<project>:<tag>`, where
`<tag>` is the default variant of `.daemonless/config.yaml`, or `latest` when no
variant is marked as default.

### Keywords: fjord/

The presence of this directory is what opts a project into the catalog. Removing
it (or adding `exclude`) takes the project out without losing its data.

- `category` (mandatory): Store category. Use one of the categories accepted by
  dbuild: `Automation & Comms`, `Base`, `Databases`, `DevOps`, `Media & Photos`, `Media
  Automation`, `Monitoring`, `Networking`, `Productivity & Docs`, `Security`,
  `Storage & Backup`.
- `port` (optional): Shorthand for a single web TCP port. Ignored when
  `ports/{name}/` is present. With neither, no port is published: the app still
  installs, with nothing to open and no `cit:` written.
- `ports/{name}/` (optional): Ports of the application. See below.
- `icon.svg` | `icon.png` (optional): The application icon, as a file (not a
  URL). Copied to `.daemonless/logo.*`, which the catalog builder publishes as
  `icons/<project>.*`. SVG preferred; a raster must be square, 256x256 to
  512x512 px and at most 64 KB. `icon.svg` wins over `icon.png`.
- `appjail/{file}` (optional): AppJail bundle overrides. See below.
- `exclude` (optional): An empty file that, when present, skips the project even
  though `fjord/` exists.
- `noweb` (optional): An empty file marking the application as not having an
  HTTP web UI. With it, the script skips the `cit:` block in
  `.daemonless/config.yaml`, so fjord does not render an **Open** button even
  when ports are published. The ports themselves, and their `PORT_<n>` wizard
  variables, are still declared.
- `upstream_url` (optional): The upstream project (source repository). Defaults to `https://github.com/AppJail-makejails/<project>`.
- `web_url` (optional): The upstream project's website. Defaults to `${upstream_url}`.
- `mandatory` (optional): Space-separated list of environment variables the
  install wizard must treat as required, independent of the image's own
  `mandatory` keyword. Use it for secrets fjord should generate: the image runs
  without them, so marking them `mandatory` in `oci/environment/` would
  misdocument the generic image.
- `optional` (optional): Space-separated list forced to optional in the wizard,
  even when the variable has a default. A variable in both lists is an error.

#### Keywords: fjord/ports/{name}/

The directory name is arbitrary and only orders the output. One directory
becomes one published port and one wizard variable.

- `port` (mandatory): Container port number.
- `proto` (optional, default: `tcp`): Protocol. Anything but `tcp` is written on
  the container side only (`53:53/udp`), because a variable name cannot contain
  `/`. fjord names the variable `PORT_<port>` for TCP and `PORT_<port>_<PROTO>`
  otherwise.
- `host` (optional, default: the value of `port`): Host-side port, used as the
  wizard default.
- `descr` (mandatory): Description, shown as the port label in the install
  wizard.
- `web` (optional): An empty file marking this as the web port. It is emitted
  first and its number becomes `cit.port`. When no port is marked, the first
  directory is used. **The web port must come first**: dbuild parameterizes only
  the first port of the compose, positionally, while fjord names `WEB_PORT` by
  `cit.port`; disagreeing orders map `WEB_PORT` to the wrong container port.
- `optional` (optional): An empty file that appends `(optional)` to the
  description. fjord recognizes an optional port only by that word in the label,
  and drops the publish line when the user leaves it empty.

Only the web port is configurable on the AppJail engine: dbuild renders the
remaining ports with literal host ports. To make them configurable, ship an
`appjail/appjail-director.yml` override referencing them as `!ENV '${PORT_53}'`
and list them in `appjail/.env`.

#### Keywords: fjord/appjail/

Files here replace the ones dbuild would render for the AppJail bundle. Each is
copied verbatim; only these four names are recognized, anything else is ignored
with a warning:

- `Makejail` (optional): Must declare `ARG tag=` and a literal
  `OPTION from=ghcr.io/appjail-makejails/%%PROJECT%%:${tag}`. fjord pins the
  version through that argument and parses that line for updates and rollback.
- `template.conf` (optional): Jail parameters. fjord strips host-side hooks
  (`exec.prestart`, `exec.poststart`, `exec.prestop`, `exec.poststop`,
  `exec.created`, `exec.release`, `exec.prepare`) before writing it.
- `appjail-director.yml` (optional): Must mount every container path the compose
  declares, with `device: !ENV '${VAR}'`; fjord joins the two by container path
  and prunes any volume it cannot resolve.
- `.env` (optional): The schema of the stack's `.env`. Every environment key of
  the compose must be listed here, otherwise its value never reaches the jail.

`template/fjord/appjail/` provides the same files as a base for every project;
`fjord/appjail/` overrides them file by file.

These files are plain text, not YAML, and go through the substitution list:
`%%PROJECT%%`, `%%ALIAS%%`, `%%NAME%%`, `%%TAG%%`, `%%PORT%%` (the web port), plus
every `sub/{NAME}` of the project and of `template/sub/`.

The script validates the overrides and fails if the `Makejail` has no `ARG tag=`,
if its `OPTION from=` names the image through a variable, if the director misses
a mount point, or if `.env` misses an environment key.

### Keywords added to existing directories

- `volumes/{name}/descr` (optional): Description of the volume, shown in the
  install wizard. Defaults to the last component of `mountpoint`. The host side
  is generated as `/containers/<project>/<basename>`, which fjord treats as
  managed storage and provisions itself.
- `oci/environment/{name}/type` (optional): Variable type. One of `string`,
  `port`, `path`, `zfs_dataset`, `secret`, `image_tag`, `public_url`, `bool`,
  `int`, `choice`, `size`. A `secret` that is required and left empty is
  generated by fjord at install time.
- `oci/environment/{name}/level` (optional): Where the wizard shows the
  variable: `primary`, `options` or `advanced`. When absent, fjord decides from
  the type.
- `oci/environment/{name}/format` (optional): Encoding of a generated secret,
  `hex` or `base64`.
- `oci/environment/{name}/options` (optional): Allowed values for `type: choice`,
  one per line.

The existing `descr`, `default`, `mandatory`, `inherit` and `oci/empty_env`
keywords keep their meaning. A variable is marked optional when it has neither
`mandatory` nor `default`, unless `fjord/mandatory` or `fjord/optional` says
otherwise; those lists take precedence.

### Which environment variables to declare

Declare a variable only when it meets one of these:

1. The `entrypoint.sh` consumes it (`PUID`, `PGID`, `UMASK`).
2. Without it the application does not start, or starts insecurely
   (authentication, secrets).
3. It wires the stack: public URL, database, storage paths.

Everything else belongs in `howto`, linking to the upstream documentation
instead of copying it. A variable written into the compose is always set, possibly
empty, and some applications crash on an empty value; documenting without
injecting is only possible in the README.

Applications with a dynamic configuration namespace (gitea's
`GITEA__<section>__<key>`, writefreely's `config.ini`) are not enumerated: cover
the few keys needed for a working first boot and leave the rest to the
configuration file, which lives inside the persisted volume. Users can also edit
the stack files directly and Apply.

Review the declared set when the port version changes, not on every upstream
release.

`oci/environment/{name}/mandatory` describes the image: it renders as
`(mandatory)` in the README and must only be used when the image itself refuses
to start without the value. Requirements that exist only in the catalog belong
in `fjord/mandatory`.

### Building the catalog

```
$ cd fjord-catalog
$ go run . -sources ../fjord.yaml -repos-dir .. -dbuild ../dbuild \
           -out ../fjord/v1 -apps flatnotes
```

`fjord.yaml` selects the projects (`provider: local`, `path: wrkdir`), brands the
catalog and points at `icon.png`. The output is a set of static files served over
HTTPS; `.github/workflows/fjord.yaml` builds and publishes it to GitHub Pages,
using every project with a `fjord/` directory as the app list.

A manifest without an `appjail:` block cannot be installed on the AppJail engine,
so both the script and the workflow treat a missing bundle as an error; the script
only ensures `appjail: true` is set.
