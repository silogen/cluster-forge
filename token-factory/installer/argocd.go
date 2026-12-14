package main

import (
	"context"
	"fmt"
	"os"
	"strings"

	"k8s.io/apimachinery/pkg/apis/meta/v1/unstructured"
	"k8s.io/client-go/dynamic"
	"sigs.k8s.io/yaml"
)

// helmOnly holds the packages that the argocd output leaves out. The package
// aiwb-demo-secrets reads its passwords back with the Helm function lookup,
// which gives nothing under Argo CD, so each sync would make new passwords.
// seaweedfs does the same for its S3 keys. `install <profile> --only
// <package>` installs such a package as a Helm release.
var helmOnly = map[string]bool{"aiwb-demo-secrets": true, "seaweedfs": true}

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

var argocdApplications = gvr("argoproj.io", "v1alpha1", "applications")

// tokenFactoryApplications names the Argo CD Applications, in all namespaces,
// that install a part of token-factory. A cluster with no Application CRD
// has none.
func tokenFactoryApplications(ctx context.Context, client dynamic.Interface) ([]string, error) {
	list, err := client.Resource(argocdApplications).List(ctx, listAll)
	if isNotFound(err) {
		return nil, nil
	}
	if err != nil {
		return nil, fmt.Errorf("cannot list the Argo CD Applications: %w", err)
	}
	var names []string
	for _, app := range list.Items {
		path, _, _ := unstructured.NestedString(app.Object, "spec", "source", "path")
		if strings.HasPrefix(path, "token-factory/") {
			names = append(names, app.GetNamespace()+"/"+app.GetName())
		}
	}
	return names, nil
}

// refuseArgocdInstall stops an uninstall on a cluster that Argo CD installed.
// The Helm release of aiwb-demo-secrets owns the namespaces dex and postgres,
// so its removal deletes the objects that Argo CD put in them, the PostgreSQL
// volume too.
func refuseArgocdInstall(ctx context.Context, client dynamic.Interface) error {
	apps, err := tokenFactoryApplications(ctx, client)
	if err != nil || len(apps) == 0 {
		return err
	}
	return fmt.Errorf("Argo CD Applications install token-factory packages on this cluster: %s\n"+
		"  uninstall would delete namespaces with the objects that Argo CD put in them\n"+
		"  delete these Applications first with kubectl delete or argocd app delete --cascade=false,\n"+
		"  which keep their objects, or remove the packages by hand",
		strings.Join(apps, " "))
}
