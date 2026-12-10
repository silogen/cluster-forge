package main

import (
	"sort"
	"testing"

	"sigs.k8s.io/yaml"
)

// The yaml keeps the shell form of every probe and this file keeps the Go
// probes. A capability that only one of them knows is a capability that the
// two forms disagree about.
func TestEveryCapabilityOfTheYamlHasAGoProbe(t *testing.T) {
	raw, err := assets.ReadFile("assets/capabilities.yaml")
	if err != nil {
		t.Fatal(err)
	}
	var fromYaml map[string]struct {
		Probe string `json:"probe"`
	}
	if err := yaml.Unmarshal(raw, &fromYaml); err != nil {
		t.Fatal(err)
	}

	var names []string
	for name := range fromYaml {
		names = append(names, name)
	}
	sort.Strings(names)
	for _, name := range names {
		if _, ok := probes[name]; !ok {
			t.Errorf("capabilities.yaml declares %s, the binary has no probe for it", name)
		}
	}
	for name := range probes {
		if _, ok := fromYaml[name]; !ok {
			t.Errorf("the binary probes %s, capabilities.yaml does not declare it", name)
		}
	}
}

func TestProfilesLoadAndNameEveryPackage(t *testing.T) {
	names, err := profileNames()
	if err != nil {
		t.Fatal(err)
	}
	if len(names) == 0 {
		t.Fatal("no profile is embedded")
	}
	for _, name := range names {
		declared, err := loadProfileHead(name)
		if err != nil {
			t.Fatalf("%s: %v", name, err)
		}
		vars := map[string]string{}
		for _, v := range declared {
			vars[v] = "x"
		}
		p, err := loadProfile(name, vars)
		if err != nil {
			t.Fatalf("%s: %v", name, err)
		}
		if p.Name == "" {
			t.Errorf("%s: the profile has no name", name)
		}
		if len(p.Packages) == 0 {
			t.Errorf("%s: the profile holds no package", name)
		}
		for _, entry := range p.Packages {
			if _, err := loadPackageMeta(entry.Name); err != nil {
				t.Errorf("%s: %v", name, err)
			}
			if _, err := loadChart(entry.Name); err != nil {
				t.Errorf("%s: chart of %s: %v", name, entry.Name, err)
			}
		}
	}
}

func TestTokenFactoryExtendsDefaultInOrder(t *testing.T) {
	base, err := loadProfile("default", nil)
	if err != nil {
		t.Fatal(err)
	}
	tf, err := loadProfile("token-factory", map[string]string{
		"domain": "example.com", "gatewayServiceType": "ClusterIP", "gatewayExternalIP": "10.0.0.1",
	})
	if err != nil {
		t.Fatal(err)
	}
	for i, entry := range base.Packages {
		if tf.Packages[i].Name != entry.Name {
			t.Fatalf("package %d of token-factory is %s, the base has %s",
				i, tf.Packages[i].Name, entry.Name)
		}
	}
	if len(tf.Packages) <= len(base.Packages) {
		t.Fatal("token-factory adds no package of its own")
	}
}

func TestARequiredVariableWithoutAValueStops(t *testing.T) {
	if _, err := loadProfile("token-factory", nil); err == nil {
		t.Fatal("token-factory loaded without the domain variable")
	}
}

func TestAnUndeclaredVariableStops(t *testing.T) {
	if _, err := loadProfile("default", map[string]string{"nowhere": "x"}); err == nil {
		t.Fatal("a variable that the profile does not declare was accepted")
	}
}

func TestPackagesOfOtherProfiles(t *testing.T) {
	record := map[string]recordEntry{
		"default":       {Packages: []string{"kyverno", "kserve"}},
		"token-factory": {Packages: []string{"kyverno", "kserve", "aiwb"}},
	}
	keep := packagesOfOtherProfiles(record, "token-factory")
	if !keep["kyverno"] || !keep["kserve"] {
		t.Error("a package of another recorded profile was not kept")
	}
	if keep["aiwb"] {
		t.Error("a package of this profile only was kept")
	}
}

func TestCrdNamesOfAManifest(t *testing.T) {
	manifest := `apiVersion: v1
kind: Service
metadata:
  name: svc
---
apiVersion: apiextensions.k8s.io/v1
kind: CustomResourceDefinition
metadata:
  name: things.example.com
`
	got := crdNamesOf(manifest)
	if len(got) != 1 || got[0] != "things.example.com" {
		t.Errorf("crdNamesOf gave %v", got)
	}
}

func TestOverlappingProfile(t *testing.T) {
	base := []string{"kyverno", "kserve"}
	record := map[string]recordEntry{"default": {Packages: base}}

	if other, _ := overlappingProfile(record, "default", "", base); other != "" {
		t.Error("an install of the same profile is an upgrade, not an overlap")
	}
	if other, _ := overlappingProfile(record, "token-factory", "default",
		[]string{"kyverno", "kserve", "aiwb"}); other != "" {
		t.Error("a profile that extends the installed one is not an overlap")
	}
	other, shared := overlappingProfile(record, "default-cpu", "",
		[]string{"kyverno", "kserve", "aim-catalog"})
	if other != "default" || len(shared) != 2 {
		t.Errorf("two profiles over the same packages gave %q %v", other, shared)
	}
	if other, _ := overlappingProfile(record, "other", "", []string{"nothing"}); other != "" {
		t.Error("a profile with no shared package is not an overlap")
	}
}

func TestLoadProfileKeepsExtends(t *testing.T) {
	p, err := loadProfile("token-factory", map[string]string{
		"domain": "example.com", "gatewayServiceType": "ClusterIP", "gatewayExternalIP": "10.0.0.1",
	})
	if err != nil {
		t.Fatal(err)
	}
	if p.Extends != "default" {
		t.Errorf("token-factory extends %q", p.Extends)
	}
}

func TestASharedCRDOfAKeptPackageIsProtected(t *testing.T) {
	// envoy-gateway of token-factory ships the Gateway API CRDs in a subchart, and
	// gateway-api-crds of default ships the same names. The uninstall of token-factory
	// must leave them to the profile that stays.
	base := chartCRDNames("gateway-api-crds")
	if len(base) == 0 {
		t.Fatal("gateway-api-crds ships no CRD, the fixture is wrong")
	}
	tf := map[string]bool{}
	for _, name := range chartCRDNames("envoy-gateway") {
		tf[name] = true
	}
	var shared []string
	for _, name := range base {
		if tf[name] {
			shared = append(shared, name)
		}
	}
	if len(shared) == 0 {
		t.Skip("envoy-gateway no longer ships the Gateway API CRDs")
	}

	protected := protectedCRDNames([]string{"gateway-api-crds"})
	for _, name := range shared {
		if !protected[name] {
			t.Errorf("%s is shared with a package that stays, it is not protected", name)
		}
	}
}
