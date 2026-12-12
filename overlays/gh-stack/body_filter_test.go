package github

import (
	"encoding/json"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"

	"github.com/cli/go-gh/v2/pkg/api"
)

type outboundRecorder func(*http.Request) (*http.Response, error)

func (f outboundRecorder) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }

func TestStackCreateBody(t *testing.T) {
	shell, err := exec.LookPath("sh")
	if err != nil {
		t.Fatal(err)
	}
	filter := filepath.Join(t.TempDir(), "body filter")
	if err := os.WriteFile(filter, []byte("#!"+shell+"\n"+`test -z "$GH_TOKEN" || exit 1
cat
`), 0700); err != nil {
		t.Fatal(err)
	}
	t.Setenv("GH_TOKEN", "fixture")
	t.Setenv("GH_STACK_CREATE_BODY_METADATA", "details")
	for _, mode := range []string{"manual", "filter", "unavailable"} {
		t.Run(mode, func(t *testing.T) {
			t.Setenv("GH_STACK_CREATE_BODY_FILTER", map[string]string{"filter": filter, "unavailable": filter + "-missing"}[mode])
			calls := 0
			mock := outboundRecorder(func(r *http.Request) (*http.Response, error) {
				calls++
				var v struct {
					Query     string
					Variables struct {
						Input struct {
							HeadRefName, BaseRefName, Title, Body string
							Draft                                 bool
						}
					}
				}
				if err := json.NewDecoder(r.Body).Decode(&v); err != nil {
					t.Fatal(err)
				}
				var response string
				switch {
				case strings.Contains(v.Query, "RepositoryID"):
					response = `{"data":{"repository":{"id":"repo"}}}`
				case strings.Contains(v.Query, "CreatePullRequest"):
					got := v.Variables.Input
					head := got.HeadRefName
					base := map[string]string{"lower": "main", "upper": "lower"}[head]
					if base == "" || got.BaseRefName != base || got.Title != "title "+head || !got.Draft {
						t.Fatal(got)
					}
					if mode == "filter" {
						var details map[string]string
						if err := json.Unmarshal([]byte(got.Body), &details); err != nil {
							t.Fatal(err)
						}
						if details["body"] != "body "+head || details["host"] != "github.com" || details["repository"] != "org/repo" || details["head"] != head || details["base"] != base || details["metadata"] != "details" {
							t.Fatal(details)
						}
					} else if got.Body != "body "+head {
						t.Fatal(got)
					}
					response = `{"data":{"createPullRequest":{"pullRequest":{"number":1}}}}`
				default:
					t.Fatalf("unexpected request %s", v.Query)
				}
				return &http.Response{StatusCode: 200, Header: http.Header{"Content-Type": {"application/json"}}, Body: io.NopCloser(strings.NewReader(response)), Request: r}, nil
			})
			gql, err := api.NewGraphQLClient(api.ClientOptions{Host: "github.com", AuthToken: "fixture", Transport: mock})
			if err != nil {
				t.Fatal(err)
			}
			client := Client{host: "github.com", owner: "org", repo: "repo", slug: "org/repo", gql: gql}
			for _, pair := range [][2]string{{"main", "lower"}, {"lower", "upper"}} {
				if _, err := client.CreatePR(pair[0], pair[1], "title "+pair[1], "body "+pair[1], true); err != nil {
					t.Fatal(err)
				}
			}
			if calls != 4 {
				t.Fatalf("expected four existing requests, got %d", calls)
			}
		})
	}
}
