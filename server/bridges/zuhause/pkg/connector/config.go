package connector

import (
	_ "embed"

	up "go.mau.fi/util/configupgrade"
)

//go:embed example-config.yaml
var ExampleConfig string

// Config ist der Block network: in der config.yaml der Bridge.
type Config struct {
	DefaultHAURL string       `yaml:"default_ha_url"`
	Hermes       HermesConfig `yaml:"hermes"`
	Status       StatusConfig `yaml:"status"`
}

// HermesConfig: Zugang zur Responses-API von Hermes.
type HermesConfig struct {
	URL            string `yaml:"url"`
	Key            string `yaml:"key"`
	Model          string `yaml:"model"`
	TimeoutSeconds int    `yaml:"timeout_seconds"`
}

func upgradeConfig(helper up.Helper) {
	helper.Copy(up.Str, "default_ha_url")
	helper.Copy(up.Str, "hermes", "url")
	helper.Copy(up.Str, "hermes", "key")
	helper.Copy(up.Str, "hermes", "model")
	helper.Copy(up.Int, "hermes", "timeout_seconds")
	helper.Copy(up.Str, "status", "pv_power")
	helper.Copy(up.Str, "status", "battery_soc")
	helper.Copy(up.Bool, "status", "widget_event")
}

func (zc *ZuhauseConnector) GetConfig() (string, any, up.Upgrader) {
	return ExampleConfig, &zc.Config, &up.StructUpgrader{
		SimpleUpgrader: up.SimpleUpgrader(upgradeConfig),
		Base:           ExampleConfig,
	}
}
