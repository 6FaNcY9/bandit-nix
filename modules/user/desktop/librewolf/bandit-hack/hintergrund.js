// Watches responses the browser received anyway and remembers, per tab, header names and cookie flags.
// Sends nothing on its own. The container header is added only while its switch is on.
import {CONTAINER_HEADER, cookieFlaggen, headerBefund, headerWert} from "./seite.js";

const ALLES = {urls: ["<all_urls>"]};
const MAX_COOKIES = 200; // per tab
const seiten = new Map(); // tabId -> {requestId, url, status, header, cookies}

const melden = (tabId) => browser.runtime.sendMessage({art: "neu", tabId}).catch(() => {}); // no sidebar open

browser.webRequest.onHeadersReceived.addListener(
  ({tabId, type, requestId, url, statusCode, responseHeaders = []}) => {
    if (tabId < 0) return;
    let seite = seiten.get(tabId);
    if (type === "main_frame") {
      // Redirects keep their requestId: cookies set on the way (login) stay in the list.
      if (seite?.requestId !== requestId) seite = {requestId, cookies: new Map()};
      Object.assign(seite, {url, status: statusCode, header: headerBefund(responseHeaders)});
      seiten.set(tabId, seite);
    }
    if (!seite) return;
    const cookies = cookieFlaggen(responseHeaders);
    const host = new URL(url).host;
    for (const cookie of cookies) {
      const schluessel = `${host}\n${cookie.name}`;
      if (seite.cookies.size < MAX_COOKIES || seite.cookies.has(schluessel)) {
        seite.cookies.set(schluessel, {host, ...cookie});
      }
    }
    if (type === "main_frame" || cookies.length) melden(tabId);
  },
  ALLES,
  ["responseHeaders"],
);

browser.tabs.onRemoved.addListener((tabId) => seiten.delete(tabId));

async function mitContainer({cookieStoreId, requestHeaders}) {
  // Tabs without a container and requests of the browser itself have no identity: no header.
  if (!cookieStoreId?.startsWith("firefox-container-")) return {};
  const identitaet = await browser.contextualIdentities.get(cookieStoreId).catch(() => null);
  if (!identitaet) return {};
  const rest = requestHeaders.filter((h) => h.name.toLowerCase() !== CONTAINER_HEADER.toLowerCase());
  return {requestHeaders: [...rest, {name: CONTAINER_HEADER, value: headerWert(identitaet.name)}]};
}

// The switch lives in memory only: after a browser restart it is off again.
function schalten(an) {
  const ereignis = browser.webRequest.onBeforeSendHeaders;
  if (an) ereignis.addListener(mitContainer, ALLES, ["blocking", "requestHeaders"]);
  else ereignis.removeListener(mitContainer);
}

browser.runtime.onMessage.addListener(async ({art, tabId, an}) => {
  if (art === "schalten") schalten(an);
  if (art === "seite") {
    const seite = seiten.get(tabId);
    return {
      containerAn: browser.webRequest.onBeforeSendHeaders.hasListener(mitContainer),
      seite: seite && {url: seite.url, status: seite.status, header: seite.header, cookies: [...seite.cookies.values()]},
    };
  }
});
