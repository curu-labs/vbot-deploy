// Command hub-init copies the packaged Hub catalog into the Pod's emptyDir.
package main

import (
	"io/fs"
	"log"
	"os"
	"path/filepath"
)

func main() {
	if len(os.Args) != 2 {
		log.Fatal("usage: hub-init <destination>")
	}
	src := os.DirFS("/opt/vbot/hub")
	dest := os.Args[1]
	// A failed init can leave partial files in the same Pod's volume. Overwrite
	// them on retry, without removing anything outside the packaged catalog.
	err := fs.WalkDir(src, ".", func(name string, entry fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		target := filepath.Join(dest, name)
		if entry.IsDir() {
			return os.MkdirAll(target, 0755)
		}
		data, err := fs.ReadFile(src, name)
		if err != nil {
			return err
		}
		return os.WriteFile(target, data, 0644)
	})
	if err != nil {
		log.Fatal(err)
	}
}
