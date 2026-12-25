package connector

import (
	"context"
	"errors"
	"math"
	"slices"
	"strconv"
	"time"

	"maunium.net/go/mautrix/bridgev2"
	"maunium.net/go/mautrix/bridgev2/simplevent"
	"maunium.net/go/mautrix/event"
)

// Status für die Homescreen-Widgets der App: Die Bridge legt ihn als Raum-State im Chat "Zuhause" ab.
// Unverschlüsselt, weil Widgets keine Schlüssel haben, und ohne Nachricht im Chat.

// StatusStateType ist der Typ des Raum-States (state_key "").
var StatusStateType = event.Type{Type: "com.deltastone.zuhause.status", Class: event.StateEventType}

// State-Events bleiben ewig in der Datenbank des Servers, deshalb gerundet und gedrosselt.
const (
	statusEvery   = 5 * time.Minute
	statusFastGap = 5 * time.Minute  // Licht, Rollos, Freigaben geändert
	statusSlowGap = 15 * time.Minute // nur PV, Speicher, Temperaturen geändert
	// Ohne Luft wäre der Takt von 5 Minuten mal um Millisekunden zu früh und eine Änderung wartete 5 Minuten länger.
	statusSlack = 30 * time.Second
)

// WidgetStatus ist der Inhalt des Raum-States. Matrix verbietet Kommazahlen in Events (Synapse lehnt das
// ganze Event mit 400 ab), deshalb nur ganze Zahlen und Temperaturen als Text ("21.5").
type WidgetStatus struct {
	Updated        int64           `json:"updated"` // ms, Zeit der Abfrage
	PVWatts        *int64          `json:"pv_watts"`
	BatteryPercent *int64          `json:"battery_percent"`
	LightsOn       []string        `json:"lights_on"`
	CoversOpen     []string        `json:"covers_open"`
	Climate        []WidgetClimate `json:"climate"`
	Exposed        []string        `json:"exposed"`
}

type WidgetClimate struct {
	Name    string  `json:"name"`
	Current *string `json:"current"`
	Target  *string `json:"target"`
}

// PortalMetadata merkt sich den zuletzt gesetzten Status, damit auch ein Neustart nichts doppelt schickt.
type PortalMetadata struct {
	WidgetStatus *WidgetStatus `json:"widget_status,omitempty"`
}

// Widget rundet den Status für den Raum-State: PV auf 100 W, Speicher auf 5 %, Temperaturen auf 0,5 °C.
func (st HomeStatus) Widget(now time.Time) WidgetStatus {
	w := WidgetStatus{
		Updated:        now.UnixMilli(),
		PVWatts:        roundInt(st.PVWatts, 100),
		BatteryPercent: roundInt(st.BatteryPercent, 5),
		// Leere Listen, nicht null.
		LightsOn:   append([]string{}, st.LightsOn...),
		CoversOpen: append([]string{}, st.CoversOpen...),
		Climate:    []WidgetClimate{},
		Exposed:    append([]string{}, st.Exposed...),
	}
	for _, c := range st.Climate {
		w.Climate = append(w.Climate, WidgetClimate{Name: c.Name, Current: halfDegrees(&c.Current), Target: halfDegrees(c.Target)})
	}
	return w
}

// roundInt rundet auf Vielfache von step. nil bleibt nil, unsinnige Werte (NaN, riesig) werden nil.
func roundInt(val *float64, step int64) *int64 {
	if val == nil || math.IsNaN(*val) || math.Abs(*val) > 1e9 {
		return nil
	}
	n := int64(math.Round(*val/float64(step))) * step
	return &n
}

// halfDegrees rundet auf 0,5 und schreibt mit Punkt: "21.5", "22".
func halfDegrees(val *float64) *string {
	if val == nil {
		return nil
	}
	doubled := *val * 2
	n := roundInt(&doubled, 1)
	if n == nil {
		return nil
	}
	s := strconv.FormatFloat(float64(*n)/2, 'f', -1, 64)
	return &s
}

// statusDue sagt, ob next in den Raum soll: nur geändert, und nicht zu bald nach dem letzten.
func statusDue(last *WidgetStatus, next WidgetStatus) bool {
	if last == nil {
		return true
	}
	since := time.Duration(next.Updated-last.Updated)*time.Millisecond + statusSlack
	if !slices.Equal(last.LightsOn, next.LightsOn) || !slices.Equal(last.CoversOpen, next.CoversOpen) ||
		!slices.Equal(last.Exposed, next.Exposed) {
		return since >= statusFastGap
	}
	if equalPtr(last.PVWatts, next.PVWatts) && equalPtr(last.BatteryPercent, next.BatteryPercent) &&
		slices.EqualFunc(last.Climate, next.Climate, func(a, b WidgetClimate) bool {
			return a.Name == b.Name && equalPtr(a.Current, b.Current) && equalPtr(a.Target, b.Target)
		}) {
		return false
	}
	return since >= statusSlowGap
}

func equalPtr[T comparable](a, b *T) bool {
	if a == nil || b == nil {
		return a == b
	}
	return *a == *b
}

// publishStatus schickt next, wenn es dran ist, und merkt es sich erst danach: Schlägt send fehl, versucht
// es die nächste Runde wieder.
func (m *PortalMetadata) publishStatus(next WidgetStatus, send func(*event.Content) error) (sent bool, err error) {
	if !statusDue(m.WidgetStatus, next) {
		return false, nil
	}
	if err = send(&event.Content{Parsed: &next}); err != nil {
		return false, err
	}
	m.WidgetStatus = &next
	return true, nil
}

// WatchStatus liest den Status alle 5 Minuten und gibt ihn an publish, bis ctx endet oder HA das Token
// ablehnt (wie NoticeListener.Run: weitere Versuche könnten die Bridge in HA aussperren). Ist HA weg,
// passiert nichts, der Raum behält den letzten Stand.
func (h *Handler) WatchStatus(ctx context.Context, publish func(WidgetStatus)) {
	ticker := time.NewTicker(statusEvery)
	defer ticker.Stop()
	for {
		now := h.now()
		states, err := h.HA.States(ctx)
		if ctx.Err() != nil {
			return
		}
		if errors.Is(err, ErrUnauthorized) {
			if h.OnUnauthorized != nil {
				h.OnUnauthorized()
			}
			return
		}
		if err == nil {
			publish(CollectStatus(states, h.Status).Widget(now))
		}
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
		}
	}
}

// queueWidgetStatus reiht den Status in die Schlange des Chats "Zuhause" ein: So kommt er nach dem Anlegen
// des Raums, und nur dort werden die Portal-Metadaten geändert.
func (c *ZuhauseClient) queueWidgetStatus(next WidgetStatus) {
	c.UserLogin.QueueRemoteEvent(&simplevent.ChatInfoChange{
		EventMeta: simplevent.EventMeta{
			Type:      bridgev2.RemoteEventChatInfoChange,
			PortalKey: c.portalKey(PortalHaus),
			Timestamp: time.Now(),
		},
		ChatInfoChange: &bridgev2.ChatInfoChange{ChatInfo: &bridgev2.ChatInfo{
			ExtraUpdates: func(ctx context.Context, portal *bridgev2.Portal) bool {
				c.applyWidgetStatus(ctx, portal, next)
				// Selbst gespeichert: true schickte jedes Mal auch die Bridge-Infos des Raums neu.
				return false
			},
		}},
	})
}

func (c *ZuhauseClient) applyWidgetStatus(ctx context.Context, portal *bridgev2.Portal, next WidgetStatus) {
	if portal.MXID == "" {
		return
	}
	meta, ok := portal.Metadata.(*PortalMetadata)
	if !ok || meta == nil {
		meta = &PortalMetadata{}
		portal.Metadata = meta
	}
	sent, err := meta.publishStatus(next, func(content *event.Content) error {
		_, err := c.UserLogin.Bridge.Bot.SendState(ctx, portal.MXID, StatusStateType, "", content, time.Now())
		return err
	})
	if err != nil {
		c.UserLogin.Log.Warn().Err(err).Str("room_id", string(portal.MXID)).Msg("Status für die Widgets nicht gesetzt")
		return
	}
	if sent {
		if err = portal.Save(ctx); err != nil {
			c.UserLogin.Log.Warn().Err(err).Msg("Status für die Widgets nicht gespeichert")
		}
	}
}
