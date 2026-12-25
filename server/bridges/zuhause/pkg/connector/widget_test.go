package connector

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"math"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"testing/synctest"
	"time"

	up "go.mau.fi/util/configupgrade"
	"maunium.net/go/mautrix/event"
)

var widgetNow = time.UnixMilli(1766692800000)

func widgetStates(pv string, extra ...HAState) []HAState {
	return append([]HAState{
		st("light.kueche", "on", map[string]any{"friendly_name": "Küche"}),
		st("cover.bad", "open", map[string]any{"friendly_name": "Bad", "current_position": 40.0}),
		st("climate.wohnzimmer", "heat", map[string]any{"friendly_name": "Wohnzimmer", "current_temperature": 21.4, "temperature": 22.0}),
		st("climate.flur", "off", map[string]any{"friendly_name": "Flur", "current_temperature": -0.2, "temperature": nil}),
		st("sensor.pv_power", pv, map[string]any{"device_class": "power", "unit_of_measurement": "kW"}),
		st("sensor.speicher", "86.6", map[string]any{"device_class": "battery", "unit_of_measurement": "%"}),
		st("switch.jellyfin_freigabe_aktiv", "on", map[string]any{"friendly_name": "Jellyfin Freigabe aktiv", "pangolin_resource_id": 1.0}),
		st("switch.pangolin_vault", "off", map[string]any{"friendly_name": "Vault"}),
		st("switch.deko", "on", map[string]any{"friendly_name": "Deko"}),
	}, extra...)
}

// noFloats: Synapse lehnt ein Event mit einer Kommazahl ganz ab.
func noFloats(t *testing.T, data []byte) {
	t.Helper()
	dec := json.NewDecoder(bytes.NewReader(data))
	dec.UseNumber()
	for {
		tok, err := dec.Token()
		if errors.Is(err, io.EOF) {
			return
		}
		if err != nil {
			t.Fatal(err)
		}
		if n, ok := tok.(json.Number); ok && strings.ContainsAny(n.String(), ".eE") {
			t.Fatalf("Kommazahl %s in %s", n, data)
		}
	}
}

func contentJSON(t *testing.T, w WidgetStatus) string {
	t.Helper()
	var data []byte
	_, err := (&PortalMetadata{}).publishStatus(w, func(c *event.Content) (err error) {
		data, err = json.Marshal(c)
		return err
	})
	if err != nil {
		t.Fatal(err)
	}
	noFloats(t, data)
	return string(data)
}

func TestWidgetStatusContent(t *testing.T) {
	got := contentJSON(t, CollectStatus(widgetStates("3.1512"), StatusConfig{}).Widget(widgetNow))
	want := `{"updated":1766692800000,"pv_watts":3200,"battery_percent":85,"lights_on":["Küche"],"covers_open":["Bad (40 %)"],` +
		`"climate":[{"name":"Flur","current":"0","target":null},{"name":"Wohnzimmer","current":"21.5","target":"22"}],"exposed":["Jellyfin"]}`
	if got != want {
		t.Fatalf("Inhalt:\n%s\n--- erwartet ---\n%s", got, want)
	}
	// Leeres Haus: null und leere Listen.
	got = contentJSON(t, CollectStatus(nil, StatusConfig{}).Widget(widgetNow))
	if got != `{"updated":1766692800000,"pv_watts":null,"battery_percent":null,"lights_on":[],"covers_open":[],"climate":[],"exposed":[]}` {
		t.Fatalf("leer: %s", got)
	}
	// Unsinnige Sensorwerte werden null statt das Event zu kippen.
	nan := math.NaN()
	got = contentJSON(t, HomeStatus{PVWatts: &nan, Climate: []ClimateStatus{{Name: "X", Current: math.Inf(1), Target: &nan}}}.Widget(widgetNow))
	if !strings.Contains(got, `"pv_watts":null`) || !strings.Contains(got, `{"name":"X","current":null,"target":null}`) {
		t.Fatalf("NaN: %s", got)
	}
}

func TestStatusDue(t *testing.T) {
	at := func(pv, light string, min float64) WidgetStatus {
		states := widgetStates(pv, st("light.flur", light, map[string]any{"friendly_name": "Flur"}))
		return CollectStatus(states, StatusConfig{}).Widget(widgetNow.Add(time.Duration(min * float64(time.Minute))))
	}
	last := at("3.2", "off", 0)
	for name, c := range map[string]struct {
		next WidgetStatus
		want bool
	}{
		"gleich, viel später":            {at("3.2", "off", 600), false},
		"gleich nach dem Runden":         {at("3.21", "off", 600), false},
		"PV nach 5 min":                  {at("3.5", "off", 5), false},
		"PV nach 10 min":                 {at("3.5", "off", 10), false},
		"PV nach 15 min":                 {at("3.5", "off", 15), true},
		"PV, Takt um 1 ms zu früh":       {at("3.5", "off", 14.99998), true},
		"Licht nach 2 min (Neustart)":    {at("3.2", "on", 2), false},
		"Licht nach 5 min":               {at("3.2", "on", 5), true},
		"Licht, Takt um 1 ms zu früh":    {at("3.2", "on", 4.99998), true},
		"Licht und PV zusammen nach 5":   {at("3.5", "on", 5), true},
		"PV fehlt (unavailable), 15 min": {at("unavailable", "off", 15), true},
	} {
		if got := statusDue(&last, c.next); got != c.want {
			t.Errorf("%s: %v, erwartet %v", name, got, c.want)
		}
	}
	if !statusDue(nil, last) {
		t.Error("noch nie geschickt: muss dran sein")
	}
}

func TestPublishStatusRestartAndRetry(t *testing.T) {
	next := CollectStatus(widgetStates("3.2"), StatusConfig{}).Widget(widgetNow)
	meta := &PortalMetadata{}
	if sent, err := meta.publishStatus(next, func(*event.Content) error { return errors.New("Synapse weg") }); sent || err == nil {
		t.Fatalf("Fehler beim Senden: %v %v", sent, err)
	}
	sends := 0
	ok := func(*event.Content) error { sends++; return nil }
	if sent, err := meta.publishStatus(next, ok); !sent || err != nil {
		t.Fatalf("nach einem Fehler neu versuchen: %v %v", sent, err)
	}

	// Neustart: Die Metadaten kommen aus der Datenbank zurück.
	data, err := json.Marshal(meta)
	if err != nil {
		t.Fatal(err)
	}
	meta = &PortalMetadata{}
	if err = json.Unmarshal(data, meta); err != nil {
		t.Fatal(err)
	}
	next = CollectStatus(widgetStates("3.2"), StatusConfig{}).Widget(widgetNow.Add(time.Hour))
	if sent, _ := meta.publishStatus(next, ok); sent || sends != 1 {
		t.Fatalf("gleicher Stand nach dem Neustart doppelt geschickt (%d)", sends)
	}
	// Zeile aus der Zeit vor den Metadaten.
	old := &PortalMetadata{}
	if err = json.Unmarshal([]byte("{}"), old); err != nil || old.WidgetStatus != nil {
		t.Fatalf("alte Zeile: %+v %v", old, err)
	}
}

type fakeTransport func(*http.Request) (*http.Response, error)

func (f fakeTransport) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }

func jsonResponse(code int, body any) *http.Response {
	data, _ := json.Marshal(body)
	return &http.Response{StatusCode: code, Header: http.Header{}, Body: io.NopCloser(bytes.NewReader(data))}
}

// Zwei Stunden mit der Uhr von synctest: PV schwankt ständig, das Licht geht einmal an, HA fehlt eine Runde.
func TestWatchStatusTwoHours(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		start := time.Now()
		polls := 0
		h := &Handler{HA: &HAClient{BaseURL: "http://ha", HTTP: &http.Client{Transport: fakeTransport(func(*http.Request) (*http.Response, error) {
			polls++
			time.Sleep(time.Duration(polls%3) * 100 * time.Millisecond) // HA antwortet mal schneller, mal langsamer
			if polls == 4 {
				return nil, errors.New("connection refused")
			}
			light := "off"
			if time.Since(start) >= 50*time.Minute {
				light = "on"
			}
			pv := []string{"1.0", "2.0"}[polls%2]
			return jsonResponse(200, widgetStates(pv, st("light.flur", light, map[string]any{"friendly_name": "Flur"}))), nil
		})}}}
		ctx, cancel := context.WithTimeout(t.Context(), 2*time.Hour+time.Minute)
		defer cancel()
		var sentAt []time.Duration
		meta := &PortalMetadata{}
		h.WatchStatus(ctx, func(next WidgetStatus) {
			_, _ = meta.publishStatus(next, func(*event.Content) error {
				sentAt = append(sentAt, time.Since(start).Round(time.Minute))
				return nil
			})
		})
		if polls != 25 {
			t.Fatalf("%d Abfragen, erwartet 25", polls)
		}
		// 0; 15 ist die Runde ohne HA; 20 hat denselben PV-Wert wie 0; ab 50 zählt das Licht.
		want := []time.Duration{0, 25, 40, 50, 65, 80, 95, 110}
		for i := range want {
			want[i] *= time.Minute
		}
		if len(sentAt) != len(want) {
			t.Fatalf("geschickt nach %v, erwartet %v", sentAt, want)
		}
		for i := range want {
			if sentAt[i] != want[i] {
				t.Fatalf("geschickt nach %v, erwartet %v", sentAt, want)
			}
		}
	})
}

func TestWatchStatusStopsOnBadToken(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		polls, unauthorized := 0, 0
		h := &Handler{
			HA: &HAClient{BaseURL: "http://ha", HTTP: &http.Client{Transport: fakeTransport(func(*http.Request) (*http.Response, error) {
				polls++
				return jsonResponse(401, nil), nil
			})}},
			OnUnauthorized: func() { unauthorized++ },
		}
		h.WatchStatus(t.Context(), func(WidgetStatus) { t.Error("mit falschem Token nichts schicken") })
		if polls != 1 || unauthorized != 1 {
			t.Fatalf("Abfragen %d, gemeldet %d, erwartet je 1", polls, unauthorized)
		}
	})
}

// widget_event ist an, auch wenn die config.yaml den Schlüssel noch nicht kennt, und lässt sich abschalten.
func TestWidgetEventConfig(t *testing.T) {
	for in, want := range map[string]string{
		"status:\n    pv_power: sensor.pv\n":                          "true",
		"status:\n    pv_power: sensor.pv\n    widget_event: false\n": "false",
	} {
		path := filepath.Join(t.TempDir(), "config.yaml")
		if err := os.WriteFile(path, []byte(in), 0o600); err != nil {
			t.Fatal(err)
		}
		_, _, upgrader := (&ZuhauseConnector{}).GetConfig()
		data, _, err := up.Do(path, false, upgrader.(up.BaseUpgrader))
		if err != nil {
			t.Fatal(err)
		}
		if !strings.Contains(string(data), "\n    widget_event: "+want+"\n") {
			t.Errorf("%q →\n%s", in, data)
		}
	}
}
