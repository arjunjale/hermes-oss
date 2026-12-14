package main

import (
	"strings"
	"testing"
)

func TestOpenCheck(t *testing.T) {
	week := make([][][2]int, 7)
	for i := range week {
		week[i] = [][2]int{{9 * 60, 16*60 + 30}}
	}
	week[1] = [][2]int{{10 * 60, 16*60 + 30}} // Monday opens later (Tower of London)
	week[0] = nil                             // closed Sundays
	week[5] = [][2]int{{11 * 60, 26 * 60}}    // Friday until 2am
	if got := openCheck(week, "2027-02-08", 9*60, 120); !strings.HasPrefix(got, "CLOSED then (open 10:00") {
		t.Fatalf("Monday 9am: %q", got)
	}
	if got := openCheck(week, "2027-02-09", 9*60, 120); got != "ok" {
		t.Fatalf("Tuesday 9am: %q", got)
	}
	if got := openCheck(week, "2027-02-07", 12*60, 60); got != "CLOSED that day" {
		t.Fatalf("Sunday: %q", got)
	}
	// Saturday 00:30 falls in Friday's late hours.
	if got := openCheck(week, "2027-02-13", 30, 60); got != "ok" {
		t.Fatalf("after midnight: %q", got)
	}
}
