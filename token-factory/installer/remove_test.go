package main

import (
	"errors"
	"reflect"
	"strings"
	"testing"
)

func TestRemoveEachContinuesAfterAFailure(t *testing.T) {
	var tried []string
	err := removeEach([]string{"a", "b", "c"}, func(item string) error {
		tried = append(tried, item)
		if item == "a" || item == "b" {
			return errors.New("refused")
		}
		return nil
	})
	if want := []string{"a", "b", "c"}; !reflect.DeepEqual(tried, want) {
		t.Errorf("tried %v, want %v", tried, want)
	}
	if err == nil || !strings.Contains(err.Error(), "a: refused") || !strings.Contains(err.Error(), "b: refused") {
		t.Errorf("error %v, want both failures", err)
	}
	if err := removeEach([]string{"a"}, func(string) error { return nil }); err != nil {
		t.Errorf("no failure gave %v", err)
	}
}

func TestNamespacesToPurgeKeepsTheNamespaceOfAFailedPackage(t *testing.T) {
	got := namespacesToPurge([]string{"aiwb", "dex", "kserve-system"}, map[string]bool{"dex": true})
	if want := []string{"aiwb", "kserve-system"}; !reflect.DeepEqual(got, want) {
		t.Errorf("got %v, want %v", got, want)
	}
}
