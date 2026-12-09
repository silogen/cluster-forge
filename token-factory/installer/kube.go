package main

import (
	"context"
	"fmt"
	"os"

	"k8s.io/cli-runtime/pkg/genericclioptions"
	"k8s.io/client-go/discovery"
	"k8s.io/client-go/dynamic"
	"k8s.io/client-go/kubernetes"
	"k8s.io/client-go/rest"
	"k8s.io/client-go/tools/clientcmd"
)

type cluster struct {
	kubeconfig string
	rest       *rest.Config
	typed      *kubernetes.Clientset
	dynamic    dynamic.Interface
	discovery  discovery.DiscoveryInterface
}

// connect opens the cluster of a cluster-admin kubeconfig: the given path,
// else KUBECONFIG.
func connect(kubeconfigArg string) (*cluster, error) {
	path, err := findKubeconfig(kubeconfigArg)
	if err != nil {
		return nil, err
	}
	c := &cluster{kubeconfig: path}
	cfg, err := clientcmd.BuildConfigFromFlags("", path)
	if err != nil {
		return nil, fmt.Errorf("kubeconfig %s: %w", path, err)
	}
	// The API server repeats a deprecation warning for every request. One line
	// per warning is enough for the operator.
	cfg.WarningHandler = rest.NewWarningWriter(os.Stderr, rest.WarningWriterOptions{Deduplicate: true})
	c.rest = cfg
	if c.typed, err = kubernetes.NewForConfig(cfg); err != nil {
		return nil, err
	}
	if c.dynamic, err = dynamic.NewForConfig(cfg); err != nil {
		return nil, err
	}
	c.discovery = c.typed.Discovery()
	if _, err := c.typed.CoreV1().Nodes().List(context.Background(), listAll); err != nil {
		return nil, fmt.Errorf("the kubeconfig does not reach the cluster: %w", err)
	}
	return c, nil
}

func (c *cluster) restClientGetter(namespace string) genericclioptions.RESTClientGetter {
	flags := genericclioptions.NewConfigFlags(false)
	flags.KubeConfig = &c.kubeconfig
	flags.Namespace = &namespace
	return flags
}

func findKubeconfig(given string) (string, error) {
	if given != "" {
		if _, err := os.Stat(given); err != nil {
			return "", fmt.Errorf("no such kubeconfig: %s", given)
		}
		return given, nil
	}
	if env := os.Getenv("KUBECONFIG"); env != "" {
		return env, nil
	}
	return "", fmt.Errorf("no kubeconfig: give --kubeconfig or set KUBECONFIG")
}
