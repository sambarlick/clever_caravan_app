# Clever Caravan

Installs and keeps the Clever Caravan integrations up to date on this rig.
Integrations are bundled with the App, so updating the App updates them.

## Setup

1. Turn on the integrations this rig needs in the Configuration tab.
2. Save, then start the App.
3. The App installs them and restarts Home Assistant.
4. Add each integration under Settings > Devices & services.

## Options

**Integrations** - one switch per integration. Turning one off removes it from
this rig.

**Check interval (minutes)** - how often the App checks for changes. The default
is 5 minutes.

## Waymote bridge (MP135)

The App can install the Waymote bridge on the MP135 over SSH and keep it up to
date.

1. Give the MP135 a DHCP reservation so its address does not change.
2. Turn on **Waymote bridge**, enter the **MP135 address**, save and restart the
   App.
3. Open the Log tab. The App prints one line to paste on the MP135, as root.
   This is only needed once.
4. The App installs the bridge at its next check.

Leave the MQTT settings blank when the Mosquitto App runs on this Home
Assistant. The App gives the bridge the right address and login.

**Updates** follow the same rules as integrations: straight away when **Restart
immediately** is on, otherwise in the update window. If a new version does not
start, or stops within 15 seconds, the App puts the previous one back and shows
why in the log. It does not try that version again until the App restarts.

**Turning the option off** stops the App managing the bridge. The bridge stays
on the MP135 and keeps running.

**After replacing or reflashing the MP135**, turn the option off, restart the
App, then turn it on again and paste the line on the new device.

## Notes

- The App only manages integrations it installed itself. Anything installed by
  HACS is left alone and noted in the log.
- Home Assistant restarts only when something has actually changed.
- Progress and any problems are shown in the Log tab.

## Support

sam.smarthome.tech@gmail.com
