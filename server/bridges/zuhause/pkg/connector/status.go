package connector

import (
	"fmt"
	"sort"
	"strconv"
	"strings"
)

// StatusConfig: feste Entitäten für PV-Leistung und Batterie-Ladestand. Leer = Heuristik (siehe unten).
type StatusConfig struct {
	PVPower    string `yaml:"pv_power"`
	BatterySoC string `yaml:"battery_soc"`
	// WidgetEvent: den Status auch als Raum-State für die Homescreen-Widgets ablegen (widget.go).
	WidgetEvent bool `yaml:"widget_event"`
}

// HomeStatus ist der Zustand des Hauses, ungerundet. Was fehlt, ist nil bzw. leer.
type HomeStatus struct {
	PVWatts        *float64
	BatteryPercent *float64
	LightsOn       []string
	CoversOpen     []string
	Climate        []ClimateStatus
	Exposed        []string
}

// ClimateStatus: Ist- und Solltemperatur einer Heizung in °C, Target nil = keine Solltemperatur.
type ClimateStatus struct {
	Name    string
	Current float64
	Target  *float64
}

// maxNames: so viele Namen zeigt eine Zeile, der Rest wird nur gezählt.
const maxNames = 8

// CollectStatus liest den Zustand des Hauses aus GET /api/states. Bewusst einfache Regeln:
//   - Licht: Domain light, Zustand on. Lichtgruppen (Attribut entity_id) zählen nicht, sonst doppelt.
//   - Offen: Domain cover, Zustand open oder opening; current_position in Klammern, wenn vorhanden.
//   - Heizung: Domain climate mit Attribut current_temperature; Solltemperatur (temperature) dahinter.
//   - PV: status.pv_power, sonst der erste Sensor mit device_class power, dessen ID "pv" enthält
//     (IDs mit "pv_power" oder "pv_leistung" zuerst).
//   - Batterie: status.battery_soc, sonst der erste Sensor mit device_class battery in %, dessen ID
//     auf einen Hausspeicher deutet (state_of_charge, _soc, ladezustand, speicher, hausbatterie).
//     Handys, Sensoren und Autos haben auch device_class battery, deshalb nur über den Namen.
//   - Freigaben: eingeschaltete Freigabe-Schalter (siehe freigaben).
//
// Was nicht da oder unavailable ist, fehlt.
func CollectStatus(states []HAState, cfg StatusConfig) HomeStatus {
	sorted := make([]HAState, len(states))
	copy(sorted, states)
	sort.Slice(sorted, func(i, j int) bool { return sorted[i].EntityID < sorted[j].EntityID })

	var st HomeStatus
	byID := make(map[string]HAState, len(sorted))
	for _, s := range sorted {
		byID[s.EntityID] = s
		switch s.Domain() {
		case "light":
			if s.State == "on" && s.Attributes["entity_id"] == nil {
				st.LightsOn = append(st.LightsOn, s.Name())
			}
		case "cover":
			if s.State == "open" || s.State == "opening" {
				name := s.Name()
				if pos, ok := s.AttrFloat("current_position"); ok {
					name += fmt.Sprintf(" (%s %%)", formatNumber(pos, 0))
				}
				st.CoversOpen = append(st.CoversOpen, name)
			}
		case "climate":
			if isUnavailable(s.State) {
				continue
			}
			cur, ok := s.AttrFloat("current_temperature")
			if !ok {
				continue
			}
			climate := ClimateStatus{Name: s.Name(), Current: cur}
			if target, ok := s.AttrFloat("temperature"); ok {
				climate.Target = &target
			}
			st.Climate = append(st.Climate, climate)
		}
	}
	if pv, ok := pickState(byID, sorted, cfg.PVPower, isPVPower); ok {
		if val, ok := parseState(pv); ok {
			if pv.AttrString("unit_of_measurement") == "kW" {
				val *= 1000
			}
			st.PVWatts = &val
		}
	}
	if bat, ok := pickState(byID, sorted, cfg.BatterySoC, isHomeBattery); ok {
		if val, ok := parseState(bat); ok {
			st.BatteryPercent = &val
		}
	}
	for _, s := range freigaben(sorted) {
		if s.State == "on" {
			st.Exposed = append(st.Exposed, freigabeName(s))
		}
	}
	return st
}

// FormatStatus baut die Antwort auf "status". Was in den Daten fehlt, fehlt auch in der Antwort.
func FormatStatus(states []HAState, cfg StatusConfig) string {
	st := CollectStatus(states, cfg)
	var climates []string
	for _, c := range st.Climate {
		line := fmt.Sprintf("%s %s °C", c.Name, formatNumber(c.Current, 1))
		if c.Target != nil {
			line += fmt.Sprintf(" (Soll %s)", formatNumber(*c.Target, 1))
		}
		climates = append(climates, line)
	}

	var b strings.Builder
	b.WriteString("🏠 Status\n")
	if len(st.LightsOn) == 0 {
		b.WriteString("💡 Kein Licht an\n")
	} else {
		fmt.Fprintf(&b, "💡 Licht an (%d): %s\n", len(st.LightsOn), joinNames(st.LightsOn))
	}
	if len(st.CoversOpen) == 0 {
		b.WriteString("🪟 Nichts offen\n")
	} else {
		fmt.Fprintf(&b, "🪟 Offen (%d): %s\n", len(st.CoversOpen), joinNames(st.CoversOpen))
	}
	if len(climates) > 0 {
		fmt.Fprintf(&b, "🌡️ Heizung: %s\n", joinNames(climates))
	}
	if st.PVWatts != nil {
		fmt.Fprintf(&b, "☀️ PV: %s\n", formatPower(*st.PVWatts))
	}
	if st.BatteryPercent != nil {
		fmt.Fprintf(&b, "🔋 Batterie: %s %%\n", formatNumber(*st.BatteryPercent, 0))
	}
	return strings.TrimRight(b.String(), "\n")
}

// pickState nimmt die konfigurierte Entität, sonst den besten Treffer der Heuristik (Rang > 0, kleinster Rang zuerst).
func pickState(byID map[string]HAState, sorted []HAState, configured string, rank func(HAState) int) (HAState, bool) {
	if configured != "" {
		s, ok := byID[configured]
		return s, ok
	}
	best, bestRank := HAState{}, 0
	for _, s := range sorted {
		if isUnavailable(s.State) {
			continue
		}
		if r := rank(s); r > 0 && (bestRank == 0 || r < bestRank) {
			best, bestRank = s, r
		}
	}
	return best, bestRank > 0
}

func isPVPower(s HAState) int {
	if s.Domain() != "sensor" || s.AttrString("device_class") != "power" {
		return 0
	}
	id := strings.ToLower(s.EntityID)
	switch {
	case strings.Contains(id, "pv_power") || strings.Contains(id, "pv_leistung"):
		return 1
	case strings.Contains(id, "pv"):
		return 2
	}
	return 0
}

func isHomeBattery(s HAState) int {
	if s.Domain() != "sensor" || s.AttrString("device_class") != "battery" || s.AttrString("unit_of_measurement") != "%" {
		return 0
	}
	id := strings.ToLower(s.EntityID)
	for _, hint := range []string{"state_of_charge", "_soc", "ladezustand", "speicher", "hausbatterie"} {
		if strings.Contains(id, hint) {
			return 1
		}
	}
	return 0
}

func isUnavailable(state string) bool {
	return state == "unavailable" || state == "unknown" || state == ""
}

func parseState(s HAState) (float64, bool) {
	if isUnavailable(s.State) {
		return 0, false
	}
	f, err := strconv.ParseFloat(s.State, 64)
	return f, err == nil
}

// formatPower zeigt Watt ab 1000 als kW mit einer Nachkommastelle.
func formatPower(val float64) string {
	if val >= 1000 || val <= -1000 {
		return formatNumber(val/1000, 1) + " kW"
	}
	return formatNumber(val, 0) + " W"
}

// formatNumber schreibt deutsch mit Komma und lässt ",0" weg.
func formatNumber(val float64, decimals int) string {
	s := strconv.FormatFloat(val, 'f', decimals, 64)
	if decimals > 0 {
		s = strings.TrimSuffix(s, "."+strings.Repeat("0", decimals))
	}
	return strings.Replace(s, ".", ",", 1)
}

func joinNames(names []string) string {
	if len(names) <= maxNames {
		return strings.Join(names, ", ")
	}
	return strings.Join(names[:maxNames], ", ") + fmt.Sprintf(" und %d weitere", len(names)-maxNames)
}
