package main

import _ "embed"

// The prototype's 16-day Japan demo trip, exported from design/src/mock.ts.
// `hermes import demo` loads it.
//
//go:embed demo/japan.json
var demoTrip []byte
