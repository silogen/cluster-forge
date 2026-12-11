package main

import (
	"context"
	"reflect"
	"strconv"
	"strings"
	"testing"

	"helm.sh/helm/v3/pkg/chart/loader"
	"helm.sh/helm/v3/pkg/chartutil"
	"helm.sh/helm/v3/pkg/engine"
	"k8s.io/apimachinery/pkg/apis/meta/v1/unstructured"
	"k8s.io/apimachinery/pkg/runtime"
	"k8s.io/apimachinery/pkg/runtime/schema"
	fakedynamic "k8s.io/client-go/dynamic/fake"
	"sigs.k8s.io/yaml"
)

var argocdTestOptions = options{
	repoURL:         "https://example.test/cluster-forge.git",
	revision:        "v9.9.9",
	argocdNamespace: "gitops",
	project:         "ai",
}

type application struct {
	Kind     string `json:"kind"`
	Metadata struct {
		Name        string            `json:"name"`
		Namespace   string            `json:"namespace"`
		Annotations map[string]string `json:"annotations"`
		Finalizers  []string          `json:"finalizers"`
	} `json:"metadata"`
	Spec struct {
		Project string `json:"project"`
		Source  struct {
			RepoURL        string `json:"repoURL"`
			TargetRevision string `json:"targetRevision"`
			Path           string `json:"path"`
			Helm           struct {
				ReleaseName  string                 `json:"releaseName"`
				ValuesObject map[string]interface{} `json:"valuesObject"`
			} `json:"helm"`
		} `json:"source"`
		Destination struct {
			Namespace string `json:"namespace"`
		} `json:"destination"`
		SyncPolicy struct {
			Automated struct {
				Prune    bool `json:"prune"`
				SelfHeal bool `json:"selfHeal"`
			} `json:"automated"`
			Retry       map[string]interface{} `json:"retry"`
			SyncOptions []string               `json:"syncOptions"`
		} `json:"syncPolicy"`
		IgnoreDifferences []map[string]interface{} `json:"ignoreDifferences"`
	} `json:"spec"`
}

func tokenFactoryParent(t *testing.T) (*profile, application) {
	t.Helper()
	p, err := loadProfile("token-factory", map[string]string{"domain": "example.test"})
	if err != nil {
		t.Fatal(err)
	}
	out, err := argocdParent(p, argocdTestOptions)
	if err != nil {
		t.Fatal(err)
	}
	var parent application
	if err := yaml.Unmarshal(out, &parent); err != nil {
		t.Fatal(err)
	}
	return p, parent
}

func TestTheParentApplicationHoldsTheResolvedProfile(t *testing.T) {
	p, parent := tokenFactoryParent(t)
	if parent.Kind != "Application" || parent.Metadata.Name != "token-factory" ||
		parent.Metadata.Namespace != "gitops" || parent.Spec.Project != "ai" ||
		parent.Spec.Destination.Namespace != "gitops" {
		t.Errorf("unexpected parent metadata: %+v", parent)
	}
	source := parent.Spec.Source
	if source.Path != "token-factory/root" || source.RepoURL != argocdTestOptions.repoURL ||
		source.TargetRevision != "v9.9.9" {
		t.Errorf("unexpected parent source: %+v", source)
	}
	if policy := parent.Spec.SyncPolicy; !policy.Automated.Prune || !policy.Automated.SelfHeal || policy.Retry == nil {
		t.Errorf("unexpected parent sync policy: %+v", policy)
	}
	if len(parent.Metadata.Finalizers) > 0 {
		t.Errorf("the parent has finalizers: %v", parent.Metadata.Finalizers)
	}

	// The packages keep the profile order and their position as the sync
	// wave. The package that uses lookup is not in the output.
	var packages []struct {
		Name      string                 `json:"name"`
		Namespace string                 `json:"namespace"`
		SyncWave  int                    `json:"syncWave"`
		Values    map[string]interface{} `json:"values"`
	}
	raw, _ := yaml.Marshal(source.Helm.ValuesObject["packages"])
	if err := yaml.Unmarshal(raw, &packages); err != nil {
		t.Fatal(err)
	}
	var want, got []string
	for i, entry := range p.Packages {
		if entry.Name == "aiwb-demo-secrets" {
			continue
		}
		meta, err := loadPackageMeta(entry.Name)
		if err != nil {
			t.Fatal(err)
		}
		want = append(want, strings.Join([]string{entry.Name, meta.Namespace, strconv.Itoa(i)}, " "))
	}
	for _, pkg := range packages {
		got = append(got, strings.Join([]string{pkg.Name, pkg.Namespace, strconv.Itoa(pkg.SyncWave)}, " "))
		if pkg.Name == "dex" && !strings.Contains(string(mustYAML(t, pkg.Values)), "issuer: https://auth.example.test") {
			t.Errorf("the dex values do not hold the domain: %v", pkg.Values)
		}
	}
	if !reflect.DeepEqual(got, want) {
		t.Errorf("the packages of the parent are\n  %v\nwant\n  %v", got, want)
	}
}

// The root chart makes one child for each package of the parent, with the
// settings that keep the objects of the site safe.
func TestTheRootChartMakesOneChildForEachPackage(t *testing.T) {
	_, parent := tokenFactoryParent(t)
	values := parent.Spec.Source.Helm.ValuesObject
	c, err := loader.Load("../root")
	if err != nil {
		t.Fatal(err)
	}
	vals, err := chartutil.ToRenderValues(c, values,
		chartutil.ReleaseOptions{Name: "token-factory", Namespace: "gitops"}, nil)
	if err != nil {
		t.Fatal(err)
	}
	rendered, err := engine.Render(c, vals)
	if err != nil {
		t.Fatal(err)
	}
	var children []application
	for _, manifest := range rendered {
		for _, doc := range strings.Split(manifest, "\n---") {
			var child application
			if err := yaml.Unmarshal([]byte(doc), &child); err != nil {
				t.Fatal(err)
			}
			if child.Kind == "Application" {
				children = append(children, child)
			}
		}
	}
	packages, _ := values["packages"].([]interface{})
	if len(children) != len(packages) || len(children) == 0 {
		t.Fatalf("%d children for %d packages", len(children), len(packages))
	}
	for i, child := range children {
		pkg := packages[i].(map[string]interface{})
		name := pkg["name"].(string)
		if child.Metadata.Name != "token-factory-"+name || child.Metadata.Namespace != "gitops" ||
			child.Spec.Project != "ai" || child.Spec.Destination.Namespace != pkg["namespace"] {
			t.Errorf("child %d: unexpected metadata %+v", i, child.Metadata)
		}
		if child.Metadata.Annotations["argocd.argoproj.io/sync-wave"] != strconv.Itoa(int(pkg["syncWave"].(float64))) {
			t.Errorf("%s: sync wave %q, want %v", name,
				child.Metadata.Annotations["argocd.argoproj.io/sync-wave"], pkg["syncWave"])
		}
		source := child.Spec.Source
		if source.Path != "token-factory/packages/"+name || source.Helm.ReleaseName != name ||
			source.RepoURL != argocdTestOptions.repoURL || source.TargetRevision != "v9.9.9" {
			t.Errorf("%s: unexpected source %+v", name, source)
		}
		if len(child.Spec.IgnoreDifferences) != 3 {
			t.Errorf("%s: %d ignoreDifferences entries, want the Kyverno, the Namespace and the StatefulSet entry", name, len(child.Spec.IgnoreDifferences))
		}
		if !reflect.DeepEqual(source.Helm.ValuesObject, mapOrNil(pkg["values"])) {
			t.Errorf("%s: the child values differ from the parent values", name)
		}
		policy := child.Spec.SyncPolicy
		if policy.Automated.Prune || policy.Retry == nil || len(child.Metadata.Finalizers) > 0 ||
			!reflect.DeepEqual(policy.SyncOptions, []string{"CreateNamespace=true", "ServerSideApply=true", "RespectIgnoreDifferences=true"}) {
			t.Errorf("%s: unexpected sync policy %+v, finalizers %v", name, policy, child.Metadata.Finalizers)
		}
	}
}

func TestOnlyInstallsOnePackageOfTheProfile(t *testing.T) {
	p := &profile{Name: "token-factory", Packages: []profilePackage{{Name: "postgres"}, {Name: "aiwb-demo-secrets"}}}
	got, err := packagesToInstall(p, "aiwb-demo-secrets")
	if err != nil || len(got) != 1 || got[0].Name != "aiwb-demo-secrets" {
		t.Errorf("got %v, %v", got, err)
	}
	if _, err := packagesToInstall(p, "dex"); err == nil {
		t.Error("a package that is not in the profile was accepted")
	}
	// The record of an earlier full install keeps its packages.
	if got := withPackage([]string{"postgres", "aiwb-demo-secrets"}, "aiwb-demo-secrets"); len(got) != 2 {
		t.Errorf("got %v", got)
	}
	if got := withPackage(nil, "aiwb-demo-secrets"); !reflect.DeepEqual(got, []string{"aiwb-demo-secrets"}) {
		t.Errorf("got %v", got)
	}
}

func mustYAML(t *testing.T, v interface{}) []byte {
	t.Helper()
	b, err := yaml.Marshal(v)
	if err != nil {
		t.Fatal(err)
	}
	return b
}

func mapOrNil(v interface{}) map[string]interface{} {
	m, _ := v.(map[string]interface{})
	return m
}

// An uninstall must not run under Argo CD: the release of aiwb-demo-secrets
// owns namespaces that hold the objects of the Argo CD install.
func TestUninstallRefusesWhileArgoCDInstallsTokenFactory(t *testing.T) {
	app := func(namespace, name, path string) *unstructured.Unstructured {
		return &unstructured.Unstructured{Object: map[string]interface{}{
			"apiVersion": "argoproj.io/v1alpha1",
			"kind":       "Application",
			"metadata":   map[string]interface{}{"name": name, "namespace": namespace},
			"spec":       map[string]interface{}{"source": map[string]interface{}{"path": path}},
		}}
	}
	client := func(objects ...runtime.Object) *fakedynamic.FakeDynamicClient {
		return fakedynamic.NewSimpleDynamicClientWithCustomListKinds(runtime.NewScheme(),
			map[schema.GroupVersionResource]string{argocdApplications: "ApplicationList"}, objects...)
	}
	ctx := context.Background()

	if err := refuseArgocdInstall(ctx, client(app("argocd", "site", "apps/site"))); err != nil {
		t.Errorf("an Application of the site stopped the uninstall: %v", err)
	}
	err := refuseArgocdInstall(ctx, client(app("argocd", "site", "apps/site"),
		app("gitops", "token-factory-dex", "token-factory/packages/dex")))
	if err == nil || !strings.Contains(err.Error(), "gitops/token-factory-dex") ||
		strings.Contains(err.Error(), "argocd/site") {
		t.Errorf("got %v, want a refusal that names gitops/token-factory-dex only", err)
	}
}
