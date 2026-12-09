package main

import (
	"strings"
	"testing"

	corev1 "k8s.io/api/core/v1"
	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
	"k8s.io/apimachinery/pkg/runtime"
	"k8s.io/apimachinery/pkg/runtime/schema"
	"k8s.io/client-go/dynamic"
	dynamicfake "k8s.io/client-go/dynamic/fake"
	"k8s.io/client-go/kubernetes/scheme"

	"helm.sh/helm/v3/pkg/chartutil"
	"helm.sh/helm/v3/pkg/engine"
)

type fakeClients struct{ client dynamic.Interface }

func (f fakeClients) GetClientFor(apiVersion, kind string) (dynamic.NamespaceableResourceInterface, bool, error) {
	return f.client.Resource(schema.GroupVersionResource{Version: "v1", Resource: "secrets"}), true, nil
}

// rendersCertificate tells if the selfsigned-tls package makes a Certificate
// on a cluster that holds the given Secrets.
func rendersCertificate(t *testing.T, secrets ...runtime.Object) bool {
	t.Helper()
	c, err := loadChart("selfsigned-tls")
	if err != nil {
		t.Fatal(err)
	}
	vals, err := chartutil.ToRenderValues(c, c.Values,
		chartutil.ReleaseOptions{Name: "selfsigned-tls", Namespace: "envoy-gateway-system"}, nil)
	if err != nil {
		t.Fatal(err)
	}
	client := dynamicfake.NewSimpleDynamicClient(scheme.Scheme, secrets...)
	rendered, err := engine.RenderWithClientProvider(c, vals, fakeClients{client})
	if err != nil {
		t.Fatal(err)
	}
	for _, manifest := range rendered {
		if strings.Contains(manifest, "kind: Certificate") {
			return true
		}
	}
	return false
}

func clusterTLS(annotations map[string]string) *corev1.Secret {
	return &corev1.Secret{
		TypeMeta: metav1.TypeMeta{APIVersion: "v1", Kind: "Secret"},
		ObjectMeta: metav1.ObjectMeta{
			Name: "cluster-tls", Namespace: "envoy-gateway-system", Annotations: annotations,
		},
	}
}

// A site, or cluster-bloom, can bring its own cluster-tls Secret. The package
// must not overwrite it, also when another Certificate of the site issued it,
// but it must keep the certificate that it made itself.
func TestTheSelfSignedCertificateKeepsTheSecretOfTheSite(t *testing.T) {
	if !rendersCertificate(t) {
		t.Error("no cluster-tls Secret: the package must make the Certificate")
	}
	if rendersCertificate(t, clusterTLS(nil)) {
		t.Error("a cluster-tls Secret of the site: the package must not make a Certificate")
	}
	issued := clusterTLS(map[string]string{"cert-manager.io/certificate-name": "selfsigned-cert"})
	if !rendersCertificate(t, issued) {
		t.Error("a cluster-tls Secret of its own Certificate: the package must keep its Certificate")
	}
	other := clusterTLS(map[string]string{"cert-manager.io/certificate-name": "letsencrypt-cert"})
	if rendersCertificate(t, other) {
		t.Error("a cluster-tls Secret of another Certificate: the package must not make a second one")
	}
}
