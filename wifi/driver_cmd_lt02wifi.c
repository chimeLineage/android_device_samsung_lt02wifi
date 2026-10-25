/*
 * Comandos de driver do wpa_supplicant e do hostapd ("DRIVER ...") pro mwifiex do kernel 6.6 do SM-T210
 * (lt02wifi), no lugar do lib_driver_cmd_mrvl do hardware/marvell/wlan. O mwifiex nao tem os comandos
 * privados da Marvell (SIOCDEVPRIVATE); dos que o HIDL do supplicant do 10 manda
 * (wpa_supplicant/hidl/1.2/sta_iface.cpp), so dois tem equivalente no cfg80211:
 *  - COUNTRY <cc>: o dominio regulatorio pelo nl80211 (o set_country do proprio driver_nl80211), e o
 *    supplicant rele a lista de canais;
 *  - MACADDR: o MAC da interface.
 * O resto (RXFILTER-*, BTCOEX*, SETSUSPENDMODE) falha com a linha no log e o framework recebe a falha.
 * As funcoes de P2P sao as que o driver_nl80211 chama com ANDROID_P2P: o mwifiex recebe os IEs de AP e
 * GO pelo proprio nl80211 e nao tem NoA nem PS de P2P por comando.
 */
#include "includes.h"

#include "common.h"
#include "driver_nl80211.h"
#include "linux_ioctl.h"

int wpa_driver_nl80211_driver_cmd(void *priv, char *cmd, char *buf, size_t buf_len)
{
	struct i802_bss *bss = priv;
	struct wpa_driver_nl80211_data *drv = bss->drv;

	if (os_strncasecmp(cmd, "COUNTRY ", 8) == 0) {
		if (wpa_driver_nl80211_ops.set_country(priv, cmd + 8) < 0) {
			wpa_printf(MSG_ERROR, "lt02wifi: %s pelo nl80211 falhou", cmd);
			return -1;
		}
		wpa_supplicant_event(drv->ctx, EVENT_CHANNEL_LIST_CHANGED, NULL);
		return 0;
	}
	if (os_strcasecmp(cmd, "MACADDR") == 0) {
		u8 mac[ETH_ALEN];

		if (linux_get_ifhwaddr(drv->global->ioctl_sock, bss->ifname, mac) < 0) {
			wpa_printf(MSG_ERROR, "lt02wifi: MAC de %s nao saiu", bss->ifname);
			return -1;
		}
		return os_snprintf(buf, buf_len, "Macaddr = " MACSTR "\n", MAC2STR(mac));
	}
	wpa_printf(MSG_ERROR, "lt02wifi: o mwifiex nao tem o comando %s", cmd);
	return -1;
}

int wpa_driver_set_p2p_noa(void *priv, u8 count, int start, int duration)
{
	(void)priv;
	wpa_printf(MSG_ERROR, "lt02wifi: o mwifiex nao tem NoA de P2P por comando (%u %d %d)",
		   count, start, duration);
	return -1;
}

int wpa_driver_get_p2p_noa(void *priv, u8 *buf, size_t len)
{
	(void)priv;
	(void)buf;
	(void)len;
	return 0;
}

int wpa_driver_set_p2p_ps(void *priv, int legacy_ps, int opp_ps, int ctwindow)
{
	(void)priv;
	wpa_printf(MSG_ERROR, "lt02wifi: o mwifiex nao tem PS de P2P por comando (%d %d %d)",
		   legacy_ps, opp_ps, ctwindow);
	return -1;
}

int wpa_driver_set_ap_wps_p2p_ie(void *priv, const struct wpabuf *beacon,
				 const struct wpabuf *proberesp,
				 const struct wpabuf *assocresp)
{
	(void)priv;
	(void)beacon;
	(void)proberesp;
	(void)assocresp;
	return 0;
}
