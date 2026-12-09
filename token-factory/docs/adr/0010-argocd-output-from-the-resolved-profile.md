---
status: accepted
date: 2026-12-09
---

# The Argo CD output is one generated parent Application

A site that has its own Argo CD wants Token Factory as Argo CD Applications,
not as Helm releases. The profile must stay the single definition of what
installs, with one set of rules for `extends`, the variables and the order.

We decided that `token-factory argocd <profile>` prints one parent
Application. Its `helm.valuesObject` holds the resolved package list: the
name, the namespace, the sync wave and the merged values of each package. The
chart `token-factory/root` makes one child Application for each entry. The
command uses `loadProfile`, the same code as `install`.

## Considered options

- One Application file for each package in git. Rejected: the values of a
  site would go into git, or a second copy of the profile rules would.
- Plain manifests from `helm template`. Rejected: nobody asked for it, and the
  Secrets that `lookup` reads back render empty.
- `Prune=false,Delete=false` as an annotation on each CRD and volume claim.
  Rejected: the packages wrap vendored and OCI charts that have no common
  annotation value, and the Application-level form of these options needs
  Argo CD 3.4 or later. The children use `automated.prune: false` and no
  finalizer in place of it.

## Consequences

- The packages `aiwb-demo-secrets` and `seaweedfs` make Secrets with
  `lookup` and are not in the output. `install --only` installs such a
  package as a Helm release before the parent goes on.
- `uninstall` refuses while an Application with a source path in
  `token-factory/` exists.
- An automatic sync never prunes. After an upgrade, an object that left a
  chart stays until a person runs a sync with prune.
- The capability check needs a cluster, so `argocd` does not run it.
  `install --only` runs it for the whole profile.
- The child Application name is `token-factory-<package>`, so it does not
  collide with an Application of the site. The Helm release name is the
  package name, as with `install`.
