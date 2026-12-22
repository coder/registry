package main

import (
	"fmt"
	"os"
	"path"
	"slices"
	"strings"
	"testing"
)

func TestValidateCoderResourceCoAuthors(t *testing.T) {
	t.Parallel()

	registryPath := t.TempDir()
	for _, namespace := range []string{"author", "alice", "bob", "MixedCase"} {
		if err := os.Mkdir(path.Join(registryPath, namespace), 0o700); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.WriteFile(path.Join(registryPath, "file"), nil, 0o600); err != nil {
		t.Fatal(err)
	}

	tests := []struct {
		name      string
		coAuthors []string
		// One substring per expected error, in order.
		wantErrs []string
	}{
		{name: "no co-authors"},
		{name: "one co-author", coAuthors: []string{"alice"}},
		{name: "several co-authors", coAuthors: []string{"bob", "alice", "MixedCase"}},
		{name: "unknown namespace", coAuthors: []string{"carol"}, wantErrs: []string{`"carol" does not match any namespace`}},
		{name: "wrong case", coAuthors: []string{"Alice"}, wantErrs: []string{`"Alice" does not match any namespace`}},
		{name: "empty value", coAuthors: []string{""}, wantErrs: []string{`"" does not match any namespace`}},
		{name: "path to a namespace", coAuthors: []string{"../author/../alice"}, wantErrs: []string{"does not match any namespace"}},
		{name: "file instead of a directory", coAuthors: []string{"file"}, wantErrs: []string{`"file" does not match any namespace`}},
		{name: "duplicate", coAuthors: []string{"alice", "bob", "alice"}, wantErrs: []string{`"alice" is listed more than once`}},
		{name: "author", coAuthors: []string{"author"}, wantErrs: []string{`"author" is already the author`}},
		{
			name:      "reports every problem",
			coAuthors: []string{"author", "alice", "alice", "carol"},
			wantErrs:  []string{"already the author", "more than once", `"carol" does not match`},
		},
	}

	for _, resourceType := range supportedResourceTypes {
		readmePath := path.Join(registryPath, "author", resourceType, "example", "README.md")
		for _, tt := range tests {
			t.Run(resourceType+"/"+tt.name, func(t *testing.T) {
				t.Parallel()

				errs := validateCoderResourceCoAuthors(tt.coAuthors, readmePath)
				if len(errs) != len(tt.wantErrs) {
					t.Fatalf("got %d errors %v, want %d", len(errs), errs, len(tt.wantErrs))
				}
				for i, want := range tt.wantErrs {
					if !strings.Contains(errs[i].Error(), want) {
						t.Errorf("error %d is %q, want it to contain %q", i, errs[i], want)
					}
				}
			})
		}
	}
}

// The frontmatter key check reads the YAML line by line, so make sure that it accepts both ways to write a list.
func TestParseCoderResourceReadmeCoAuthors(t *testing.T) {
	t.Parallel()

	for name, list := range map[string]string{
		"inline": "co_authors: [\"alice\", \"bob\"]",
		"block":  "co_authors:\n  - alice\n  - bob",
	} {
		t.Run(name, func(t *testing.T) {
			t.Parallel()

			rm := readme{
				filePath: "registry/author/modules/example/README.md",
				rawText:  fmt.Sprintf("---\ndisplay_name: Example\n%s\n---\n\n# Example\n", list),
			}
			parsed, errs := parseCoderResourceReadme("modules", rm)
			if len(errs) != 0 {
				t.Fatalf("unexpected errors: %v", errs)
			}
			if want := []string{"alice", "bob"}; !slices.Equal(parsed.frontmatter.CoAuthors, want) {
				t.Errorf("got co-authors %v, want %v", parsed.frontmatter.CoAuthors, want)
			}
		})
	}
}
