package connector

import (
	"cmp"
	"context"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"

	"maunium.net/go/mautrix/bridgev2"
	"maunium.net/go/mautrix/bridgev2/simplevent"
	"maunium.net/go/mautrix/event"

	"teamspeak/pkg/tsquery"
)

// Wer gerade im Kanal ist, für die Homescreen-Widgets der App: Die Bridge legt die Namen als Raum-State ab.
// Unverschlüsselt, weil Widgets keine Schlüssel haben, und ohne Nachricht im Raum. Die Wahrheit ist immer
// clientlist; Kommen, Gehen und Wechseln stoßen das Lesen nur an, so bleibt nach einem verpassten Ereignis nichts falsch.

// ClientsStateType ist der Typ des Raum-States (state_key "").
var ClientsStateType = event.Type{Type: "com.deltastone.teamspeak.clients", Class: event.StateEventType}

const (
	clientsDebounce = 10 * time.Second // ab dem ersten Ereignis, bündelt z. B. einen ganzen Umzug
	clientsEvery    = 5 * time.Minute  // Absicherung, falls ein Ereignis fehlt
	clientsMinGap   = time.Minute      // je Raum: State-Events bleiben ewig in der Datenbank des Servers
)

// ChannelClients ist der Inhalt des Raum-States. Nur ganze Zahlen: Matrix verbietet Kommazahlen in Events.
type ChannelClients struct {
	Updated int64    `json:"updated"` // ms, Zeit der Abfrage
	Clients []string `json:"clients"`
}

// groupClients verteilt eine clientlist auf die Kanäle in rooms, Namen sortiert, leere Kanäle mit leerer Liste.
// Ohne Query-Clients und ohne die eigenen Verbindungen. Die gelten nach Client-ID, nicht nach UID: Der Inhaber
// des Query-Logins hat mit seinem echten Client dieselbe UID und gehört in die Liste.
func groupClients(recs []tsquery.Record, own map[string]bool, rooms map[int]bool) map[int][]string {
	lists := make(map[int][]string, len(rooms))
	byCID := make(map[string]int, len(rooms))
	for cid := range rooms {
		lists[cid] = []string{}
		byCID[strconv.Itoa(cid)] = cid
	}
	for _, r := range recs {
		cid, ok := byCID[r["cid"]]
		if !ok || r["client_type"] == "1" || own[r["clid"]] || r["client_nickname"] == "" {
			continue
		}
		lists[cid] = append(lists[cid], r["client_nickname"])
	}
	for _, names := range lists {
		slices.SortFunc(names, func(a, b string) int {
			return cmp.Or(cmp.Compare(strings.ToLower(a), strings.ToLower(b)), cmp.Compare(a, b))
		})
	}
	return lists
}

// publishClients schickt die Namen, wenn sie sich geändert haben, höchstens alle 60 s je Raum. Kam der letzte
// Stand zu kurz davor, sagt again, wann es wieder geht. Gemerkt wird erst nach dem Senden: Schlägt send fehl,
// versucht es der nächste Abruf wieder.
func (m *PortalMetadata) publishClients(names []string, now time.Time, send func(*event.Content) error) (sent bool, again time.Time, err error) {
	if m.ClientsUpdated != 0 { // 0 = noch nie geschickt, auch die erste leere Liste gehört in den Raum
		if slices.Equal(m.Clients, names) {
			return false, time.Time{}, nil
		}
		if again = time.UnixMilli(m.ClientsUpdated).Add(clientsMinGap); now.Before(again) {
			return false, again, nil
		}
	}
	content := &ChannelClients{Updated: now.UnixMilli(), Clients: names}
	if err = send(&event.Content{Parsed: content}); err != nil {
		return false, time.Time{}, err
	}
	m.Clients, m.ClientsUpdated = names, content.Updated
	return true, time.Time{}, nil
}

// clientsTimer hält fest, wann clientlist das nächste Mal dran ist.
type clientsTimer struct {
	mu   sync.Mutex
	next time.Time
	wake chan struct{}
}

func newClientsTimer() *clientsTimer {
	return &clientsTimer{wake: make(chan struct{}, 1)}
}

// pull zieht den nächsten Abruf auf at vor, nie nach hinten: Sonst käme er auf einem Server, auf dem ständig
// jemand kommt und geht, nie an die Reihe. Blockiert nicht, darf also in der Lese-Goroutine laufen.
func (t *clientsTimer) pull(at time.Time) {
	t.mu.Lock()
	defer t.mu.Unlock()
	if !at.Before(t.next) {
		return
	}
	t.next = at
	select {
	case t.wake <- struct{}{}:
	default:
	}
}

func (t *clientsTimer) set(at time.Time) {
	t.mu.Lock()
	t.next = at
	t.mu.Unlock()
}

func (t *clientsTimer) at() time.Time {
	t.mu.Lock()
	defer t.mu.Unlock()
	return t.next
}

// watchClients liest clientlist sofort, dann alle 5 Minuten oder früher, wenn pull es will, bis ctx endet.
// Zwischen zwei Abrufen liegen so mindestens 10 s; den Takt gegen Flooding hält zusätzlich conn.Run.
func (c *TSClient) watchClients(ctx context.Context, conn *tsquery.Conn, publish func(cid int, names []string, now time.Time)) {
	c.clients.set(time.Now())
	timer := time.NewTimer(0)
	defer timer.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-c.clients.wake:
		case <-timer.C:
		}
		if now := time.Now(); !now.Before(c.clients.at()) {
			// Vor dem Lesen: Ein Ereignis währenddessen zieht den nächsten Abruf wieder vor.
			c.clients.set(now.Add(clientsEvery))
			c.refreshClients(ctx, conn, now, publish)
		}
		timer.Reset(time.Until(c.clients.at()))
	}
}

func (c *TSClient) refreshClients(ctx context.Context, conn *tsquery.Conn, now time.Time, publish func(cid int, names []string, now time.Time)) {
	recs, err := conn.Run(ctx, "clientlist")
	if ctx.Err() != nil {
		return
	}
	// Die Query selbst steht immer in der Liste: leer heißt Fehler, nicht "niemand da".
	if err != nil || len(recs) == 0 {
		c.log.Warn().Err(err).Msg("Wer in den Kanälen ist, nicht geladen")
		return
	}
	c.mu.Lock()
	// clientRooms vergisst keinen Kanal: Ein gelöschter soll noch seine leere Liste bekommen.
	for cid := range c.sessions {
		c.clientRooms[cid] = true
	}
	lists := groupClients(recs, c.ownClients, c.clientRooms)
	c.mu.Unlock()
	for cid, names := range lists {
		publish(cid, names, now)
	}
}

// queueClients reiht die Namen in die Schlange des Raums ein (wie queueJoinLink): So kommen sie nach dem
// Anlegen des Raums, und nur dort werden die Portal-Metadaten geändert.
func (c *TSClient) queueClients(cid int, names []string, now time.Time) {
	c.UserLogin.QueueRemoteEvent(&simplevent.ChatInfoChange{
		EventMeta: simplevent.EventMeta{
			Type:      bridgev2.RemoteEventChatInfoChange,
			PortalKey: c.portalKey(channelPortalID(cid)),
			Timestamp: now,
		},
		ChatInfoChange: &bridgev2.ChatInfoChange{ChatInfo: &bridgev2.ChatInfo{
			ExtraUpdates: func(ctx context.Context, portal *bridgev2.Portal) bool {
				c.applyClients(ctx, portal, names, now)
				// Selbst gespeichert: true schickte jedes Mal auch die Bridge-Infos des Raums neu.
				return false
			},
		}},
	})
}

func (c *TSClient) applyClients(ctx context.Context, portal *bridgev2.Portal, names []string, now time.Time) {
	if portal.MXID == "" {
		return
	}
	sent, again, err := portalMeta(portal).publishClients(names, now, func(content *event.Content) error {
		_, err := c.UserLogin.Bridge.Bot.SendState(ctx, portal.MXID, ClientsStateType, "", content, time.Now())
		return err
	})
	if err != nil {
		c.log.Warn().Err(err).Str("room_id", string(portal.MXID)).Msg("Namen im Kanal nicht gesetzt")
		return
	}
	if !again.IsZero() {
		c.pullClients(again)
	}
	if sent {
		if err = portal.Save(ctx); err != nil {
			c.log.Warn().Err(err).Msg("Namen im Kanal nicht gespeichert")
		}
	}
}

// pullClients holt clientlist um at neu, frühestens in 10 s.
func (c *TSClient) pullClients(at time.Time) {
	if soonest := time.Now().Add(clientsDebounce); at.Before(soonest) {
		at = soonest
	}
	c.clients.pull(at)
}
