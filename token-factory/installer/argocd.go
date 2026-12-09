package main

import (
	"fmt"
	"os"

	"sigs.k8s.io/yaml"
)

// helmOnly holds the packages that the argocd output leaves out. The package
// aiwb-demo-secrets reads its passwords back with the Helm function lookup,
// which gives nothing under Argo CD, so each sync would make new passwords.
// `install <profile> --only <package>` installs it as a Helm release.
var helmOnly = map[string]bool{"aiwb-demo-secrets": true}

// argocdRootPath is the chart in git that makes one child Application for
// each package of the parent.
const argocdRootPath = "token-factory/root"

func cmdArgocd(name string, opts options) error {
	if opts.repoURL == "" || opts.revision == "" {
		return fmt.Errorf("argocd needs --repo-url and --revision")
	}
	p, err := loadProfile(name, opts.vars)
	if err != nil {
		return err
	}
	out, err := argocdParent(p, opts)
	if err != nil {
		return err
	}
	_, err = os.Stdout.Write(out)
	return err
}

// argocdParent gives the parent Application of a resolved profile. Its values
// hold everything that token-factory/root needs to make the children. The
// sync wave of a package is its position in the profile, so the children
// sync in the install order.
func argocdParent(p *profile, opts options) ([]byte, error) {
	packages := []map[string]interface{}{}
	for i, entry := range p.Packages {
		if helmOnly[entry.Name] {
			continue
		}
		meta, err := loadPackageMeta(entry.Name)
		if err != nil {
			return nil, err
		}
		pkg := map[string]interface{}{
			"name":      meta.Name,
			"namespace": meta.Namespace,
			"syncWave":  i,
		}
		if len(entry.Values) > 0 {
			pkg["values"] = entry.Values
		}
		packages = append(packages, pkg)
	}

	parent := map[string]interface{}{
		"apiVersion": "argoproj.io/v1alpha1",
		"kind":       "Application",
		"metadata": map[string]interface{}{
			"name":      "token-factory",
			"namespace": opts.argocdNamespace,
		},
		"spec": map[string]interface{}{
			"project": opts.project,
			"source": map[string]interface{}{
				"repoURL":        opts.repoURL,
				"targetRevision": opts.revision,
				"path":           argocdRootPath,
				"helm": map[string]interface{}{
					"valuesObject": map[string]interface{}{
						"repoURL":         opts.repoURL,
						"revision":        opts.revision,
						"project":         opts.project,
						"argocdNamespace": opts.argocdNamespace,
						"packages":        packages,
					},
				},
			},
			"destination": map[string]interface{}{
				"server":    "https://kubernetes.default.svc",
				"namespace": opts.argocdNamespace,
			},
			// The parent holds only the child Applications, and a child has no
			// finalizer, so a pruned child leaves its objects on the cluster.
			"syncPolicy": map[string]interface{}{
				"automated": map[string]interface{}{"prune": true, "selfHeal": true},
				"retry": map[string]interface{}{
					"limit": 20,
					"backoff": map[string]interface{}{
						"duration": "15s", "factor": 2, "maxDuration": "5m",
					},
				},
			},
		},
	}
	return yaml.Marshal(parent)
}
