# token-factory installer

`token-factory` installs an AMD Enterprise AI profile on a Kubernetes
cluster that exists.

The binary holds every Helm chart of the release, the profiles, the package
metadata and the capability probes. At run time it needs no helm, kubectl, yq,
jq or git, and no access to GitHub. There is one network need left: the cluster
pulls the container images.

## Build

The recipes are in `token-factory/justfile`. `just` finds that file from
this directory too.

```sh
just assets    # needs helm and the network once, it resolves chart dependencies
just build     # needs neither
```

`just assets` copies `token-factory/capabilities.yaml`,
`token-factory/profiles`, `token-factory/packages` and the smoke-test object
into `assets/`. That directory is a copy, so it is not in git. `just all` does
both steps.

### Windows WSL

If the WSL PATH includes the Rancher Desktop `bin` directory, helm finds
`docker-credential-secretservice` and uses it. WSL has no Secret Service
daemon, so `just assets` stops before it pulls the OCI charts. Tell helm to
use the Windows credential helper:

```sh
sudo apt install libsecret-1-0
jq '.credsStore = "wincred.exe"' ~/.config/helm/registry/config.json > /tmp/h.json && mv /tmp/h.json ~/.config/helm/registry/config.json
```

Then `~/.config/helm/registry/config.json` contains:

```json
{
  "auths": {},
  "credsStore": "wincred.exe"
}
```

The version string is the argument of `build`, which defaults to the current
branch:

```sh
just build v1.2.3
```

## Use

```sh
token-factory list
token-factory install                  # the default profile, on AMD Instinct GPUs
token-factory install --no-gpu         # default-cpu, on a cluster with no GPU
token-factory install token-factory --var domain=example.com \
  --var gatewayServiceType=LoadBalancer --var gatewayExternalIP=10.0.0.10
token-factory status
token-factory uninstall token-factory --yes
token-factory uninstall                # every recorded profile, after a question
```

A blank profile name is `default`. `--no-gpu` adds `-cpu` to the name, so
`install --no-gpu` installs `default-cpu` and `install token-factory --no-gpu` installs
`token-factory-cpu`. The binary never selects a profile on its own.

`uninstall` shows what goes, what stays and which namespaces the purge
deletes, then asks `Remove? [y/N]`. `--yes` skips the question. When stdin is
not a terminal and `--yes` is absent, the command refuses before it touches
the cluster. Without a name it removes every recorded profile, a profile that
extends another recorded profile before its base. When a delete fails, the
command continues and shows all errors at the end.

The binary writes an install record into the ConfigMap `install-record` of the
namespace `aims-system`, one entry per profile. `uninstall` reads it and
keeps every package that another recorded profile holds.

The binary needs a cluster-admin kubeconfig: `--kubeconfig <path>`, or
`KUBECONFIG` when that option is absent.

## Test

```sh
just test      # makes the assets first, most tests read them
```

The tests hold the Go probes to the capabilities that `capabilities.yaml`
declares, load every profile and chart, check the variable rules, the profile
format and the install record arithmetic, and hold every `-cpu` profile to its
GPU twin. `token-factory/tests/seaweedfs-cycle.sh` needs a cluster and the
built binary. `token-factory/docs/future-work.md` keeps the open results of
the cluster tests.
