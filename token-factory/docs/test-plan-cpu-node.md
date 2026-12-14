# Test plan: token-factory on CPU-only nodes

The repeatable CPU test round of the `token-factory` installer. It applies to
any node with no GPU: a cloud VM, a bare-metal server or a local VM. The open
results are in [Future work](future-work.md).

Any Kubernetes cluster with a cluster-admin kubeconfig and a default
StorageClass is sufficient, for example a cluster that cluster-bloom made on
Kaytoo VMs. This page adds only what the `token-factory` test needs on top of
the cluster.

## 1. The cluster

One node is enough. Two nodes, one control plane and one worker, also test
the pod traffic between nodes.

Points that cost time when they are missed:

- Open the firewall between the nodes before the cluster starts. For example,
  the OCI image rejects everything but SSH.
- On a cloud network that drops packets with pod addresses, such as OCI, the
  CNI must send pod traffic between the nodes in an overlay. Without it,
  pod-to-pod packets between the nodes are lost and the install stops in
  unrelated places.
- A fresh node may hold no `kubectl`. `token-factory` does not need one, but a
  test that looks at pods does. Install it on the driver node.

## 2. The binary

Build `token-factory` from the branch under test and copy it to the driver
node, the machine that has the kubeconfig:

```bash
just token-factory/all <branch>
scp token-factory/installer/token-factory <user>@<driver node>:/tmp/
ssh <user>@<driver node> 'sudo install -m755 /tmp/token-factory /usr/local/bin/'
```

`token-factory version` must answer with the ref that `all` got. On the driver
node, set `KUBECONFIG` or give `--kubeconfig` to every command.

## 3. The round

The nodes have no GPU, so the round uses the `-cpu` profiles through `--no-gpu`.

```bash
token-factory list
token-factory validate --no-gpu        # validates default-cpu
token-factory validate token-factory --no-gpu --var domain=<ip>.nip.io   # validates token-factory-cpu
token-factory install --no-gpu --smoke-test
token-factory status
token-factory install token-factory --no-gpu --var domain=<ip>.nip.io \
                    --var gatewayServiceType=ClusterIP --var gatewayExternalIP=<node ip>
token-factory uninstall token-factory-cpu --yes   # the base profile and its CRDs must stay
token-factory uninstall                    # shows the plan and asks; answer n, then y
token-factory status                       # no profile is recorded
```

With no load balancer, give `gatewayServiceType=ClusterIP` and
`gatewayExternalIP=<node private ip>`. The domain only has to resolve for a
browser test; `<private ip>.nip.io` is enough for an install.

Do not install `default` without `--no-gpu` on a CPU node. It pulls about
80 GiB of Instinct model images through the catalog discovery pods and fills
the disk, see [Open items](future-work.md#open-items).

Checks of the round:

- After `install token-factory --no-gpu`, `aim-system` holds no accelerator detector
  DaemonSet: the `-cpu` profiles turn it off, because they hold no
  node-feature-discovery to read its result. See
  [Open items](future-work.md#open-items).
- After `install token-factory --no-gpu`, `just smoke-ui` passes. Its step 9 checks
  that a model route gives 401 without a key and with a wrong key.
  `just api-key add <client>` prints a key and a curl example, and that curl
  gives HTTP 200 on a deployed model.
- `uninstall` with no name and no `--yes` shows the plan and asks. After `n`
  nothing went away; after `y`, `status` reports no profile.

`uninstall` asks `Remove? [y/N]` on a terminal. `--yes` skips the question,
and a run whose stdin is not a terminal needs it.

Error paths to try in the same round: a missing `--var`, an unknown profile,
a command with no `--kubeconfig` and no `KUBECONFIG`, `install --no-gpu` over
an installed `default` (it must refuse and name the shared packages), and
`install default-cpu --no-gpu` (refused, the name already ends with `-cpu`).

## 4. A chart that is not released yet

The binary holds the charts, so a chart fix in silogen/core reaches a test only
after the chart is packaged into `token-factory/packages/<name>/charts/`. Do
this in a copy of `token-factory/`, never in the branch, unless the chart is a
released one.

```bash
# 1. A worktree of core with the branches of the pull requests merged.
git worktree add -b <temp> <dir> origin/<branch-a> && git -C <dir> merge origin/<branch-b>

# 2. Package as the release workflow does: the OCI name takes a "-chart" suffix,
#    and an empty image tag takes the release tag.
cp -r <dir>/helm/<chart> /tmp/pkg && cd /tmp/pkg
yq -i '.version = "<ver>" | .appVersion = "<image tag>"' Chart.yaml
yq -i '(.. | select(tag == "!!map" and has("tag") and .tag == "")) |= .tag = "<image tag>"' values.yaml
yq -i '.name = .name + "-chart"' Chart.yaml
helm package .

# 3. Vendor it into a copy of token-factory, with the dependency version of the package.
cp -r token-factory /tmp/silo-test/token-factory
cp /tmp/pkg/<chart>-<ver>.tgz /tmp/silo-test/token-factory/packages/<name>/charts/
rm /tmp/silo-test/token-factory/packages/<name>/charts/<old>.tgz
yq -i '.dependencies[0].version = "<ver>"' /tmp/silo-test/token-factory/packages/<name>/{Chart.yaml,Chart.lock}
```

Then build the assets by hand, because `just assets` runs `helm dependency
build`, which tries to pull the vendored chart from the registry again:

```bash
cd /tmp/silo-test/token-factory/installer
rm -rf assets && mkdir -p assets/tests
cp ../capabilities.yaml assets/ && cp -r ../profiles assets/profiles && cp -r ../packages assets/packages
cp ../tests/aimservice-dummy.yaml assets/tests/
find assets/packages -name Chart.lock -delete
just build <label>
```

Render the chart once with `helm template` before the cluster round. It costs
seconds and finds a missing Secret or a wrong image name before an install
takes twenty minutes.

Images built from a pull-request branch are in the private `silogenai`
repository, not in `amdenterpriseai`, and their tag is the branch name. Point
the package values at them and give an `imagePullSecrets` name, then make that
Secret as soon as the namespace exists:

```bash
until kubectl get ns <ns> >/dev/null 2>&1; do sleep 10; done
kubectl -n <ns> create secret docker-registry <name> \
  --docker-server=https://index.docker.io/v1/ \
  --docker-username=<user> --docker-password="$(cat <token file>)"
```

The kubelet retries the pull, so the Secret may appear after the Deployment.
The Docker Hub credentials of the team are in `/etc/bloom/bloom.yaml` on a
node that cluster-bloom installed. Never print them.

## 5. Clean up

Release the nodes when the round ends, for example delete Kaytoo VMs with the
Kaytoo tool. Delete every copy of a
registry token too.
