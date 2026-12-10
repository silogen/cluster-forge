package main

import (
	"reflect"
	"strings"
	"testing"

	"helm.sh/helm/v3/pkg/chartutil"
	"helm.sh/helm/v3/pkg/engine"
	"sigs.k8s.io/yaml"
)

// renderSecurityPolicies renders the aiwb package with the given modelAuth
// and returns its SecurityPolicy objects by name.
func renderSecurityPolicies(t *testing.T, modelAuth string) (map[string]map[string]interface{}, error) {
	t.Helper()
	c, err := loadChart("aiwb")
	if err != nil {
		t.Fatal(err)
	}
	vals, err := chartutil.ToRenderValues(c, map[string]interface{}{"modelAuth": modelAuth},
		chartutil.ReleaseOptions{Name: "aiwb", Namespace: "aiwb"}, nil)
	if err != nil {
		t.Fatal(err)
	}
	rendered, err := engine.Render(c, vals)
	if err != nil {
		return nil, err
	}
	policies := map[string]map[string]interface{}{}
	for name, manifest := range rendered {
		if !strings.HasPrefix(name, "aiwb/templates/") {
			continue
		}
		for _, doc := range strings.Split(manifest, "\n---") {
			var obj map[string]interface{}
			if err := yaml.Unmarshal([]byte(doc), &obj); err != nil {
				t.Fatal(err)
			}
			if obj["kind"] == "SecurityPolicy" {
				meta := obj["metadata"].(map[string]interface{})
				policies[meta["name"].(string)] = obj
			}
		}
	}
	return policies, nil
}

func TestTheDefaultModelAuthIsOneAPIKeyPolicy(t *testing.T) {
	policies, err := renderSecurityPolicies(t, "apiKey")
	if err != nil {
		t.Fatal(err)
	}
	if len(policies) != 1 || policies["workloads-api-key"] == nil {
		t.Fatalf("got the policies %v, want only workloads-api-key", keysOf(policies))
	}
	spec := policies["workloads-api-key"]["spec"].(map[string]interface{})
	want := map[string]interface{}{
		"credentialRefs": []interface{}{
			map[string]interface{}{"group": "", "kind": "Secret", "name": "model-api-keys"},
		},
		"extractFrom": []interface{}{
			map[string]interface{}{"headers": []interface{}{"Authorization"}},
		},
		"sanitize": true,
	}
	if !reflect.DeepEqual(spec["apiKeyAuth"], want) {
		t.Errorf("apiKeyAuth is %v, want %v", spec["apiKeyAuth"], want)
	}
	selector := spec["targetSelectors"].([]interface{})[0].(map[string]interface{})
	expr := selector["matchExpressions"].([]interface{})[0].(map[string]interface{})
	if selector["kind"] != "HTTPRoute" || expr["key"] != "aim.eai.amd.com/service" || expr["operator"] != "Exists" {
		t.Errorf("the policy targets %v, want the HTTPRoutes of aim-engine", selector)
	}

	c, err := loadChart("aiwb")
	if err != nil {
		t.Fatal(err)
	}
	if c.Values["modelAuth"] != "apiKey" {
		t.Errorf("the default modelAuth is %v, want apiKey", c.Values["modelAuth"])
	}
}

func TestModelAuthJwtGivesOnlyTheTokenPolicy(t *testing.T) {
	policies, err := renderSecurityPolicies(t, "jwt")
	if err != nil {
		t.Fatal(err)
	}
	if len(policies) != 1 || policies["workloads-jwt"] == nil {
		t.Fatalf("got the policies %v, want only workloads-jwt", keysOf(policies))
	}
}

func TestAnUnknownModelAuthStops(t *testing.T) {
	_, err := renderSecurityPolicies(t, "none")
	if err == nil || !strings.Contains(err.Error(), "modelAuth must be") {
		t.Fatalf("modelAuth none gave the error %v, want the modelAuth failure", err)
	}
}

func keysOf(m map[string]map[string]interface{}) []string {
	var keys []string
	for k := range m {
		keys = append(keys, k)
	}
	return keys
}
