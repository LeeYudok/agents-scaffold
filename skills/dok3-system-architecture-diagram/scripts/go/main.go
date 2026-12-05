package main

import (
	"encoding/json"
	"flag"
	"os"
)

func main() {
	flag.Parse()
	_ = json.NewEncoder(os.Stdout).Encode(map[string]any{
		"ok":    true,
		"skill": "dok3-system-architecture-diagram",
		"args":  flag.Args(),
	})
}
