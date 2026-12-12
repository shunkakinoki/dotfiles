package github

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"time"
)

// Only new layers reach CreatePR. Render after template and editor selection
// so neither path can overwrite the final body or change an existing PR.
func (c *Client) filterCreateBody(base, head, body string) string {
	filter := os.Getenv("GH_STACK_CREATE_BODY_FILTER")
	if !filepath.IsAbs(filter) {
		return body
	}
	input, err := json.Marshal(map[string]string{
		"host": c.host, "repository": c.slug, "base": base, "head": head,
		"body": body, "metadata": os.Getenv("GH_STACK_CREATE_BODY_METADATA"),
	})
	if err != nil {
		return body
	}
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, filter)
	// The renderer must not inherit the credentials of the publishing client.
	cmd.Env = []string{"PATH=" + os.Getenv("PATH")}
	cmd.Stdin = bytes.NewReader(input)
	cmd.Stderr = os.Stderr
	out, err := cmd.Output()
	if err != nil || len(bytes.TrimSpace(out)) == 0 {
		fmt.Fprintln(os.Stderr, "gh-stack: body filter unavailable; using original description")
		return body
	}
	return string(out)
}
