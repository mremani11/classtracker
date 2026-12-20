// PHASE 2 ONLY. A tiny scheduler that sends APNs "location" pushes every 10 minutes during each class, so the
// Location Push Service Extension takes a reading even if the app isn't running.
//
// Runs as a Cloudflare Worker with a cron trigger every minute (free plan), or any server with cron.
// Needs: your APNs auth key (.p8) from the paid Apple Developer account, its key id, your team id,
// and the location push token the app uploads (startMonitoringLocationPushes).
//
// wrangler.toml:
//   [triggers]
//   crons = ["* * * * *"]
//   [vars]
//   TEAM_ID = "XXXXXXXXXX"
//   KEY_ID = "YYYYYYYYYY"
//   BUNDLE_ID = "com.example.classtracker"
//   APNS_HOST = "api.push.apple.com"   # "api.sandbox.push.apple.com" for debug builds
// secrets: APNS_KEY_P8 (contents of the .p8 file), and a KV namespace CLASSES holding
//   { "token": "<location push token hex>", "occurrences": [{ "id": "...", "start": "ISO", "end": "ISO" }] }
// which the app uploads whenever the schedule changes (the app computes the occurrences).

export default {
  async scheduled(_event, env) {
    const data = await env.CLASSES.get("schedule", "json");
    if (!data?.token) return;
    const now = Date.now();
    const minute = (d) => Math.floor(d / 60000);

    for (const occ of data.occurrences ?? []) {
      const start = Date.parse(occ.start), end = Date.parse(occ.end);
      // Every 10 minutes from 5 minutes in until 5 minutes before the end. A 75-minute class
      // uses about 8 pushes; Apple allows roughly 360 a day per device, refilled over time.
      const checks = [];
      for (let t = start + 5 * 60000; t <= end - 5 * 60000; t += 10 * 60000) checks.push(t);
      if (checks.some((t) => minute(t) === minute(now))) {
        await sendLocationPush(env, data.token, { occurrenceID: occ.id });
      }
    }
  },
};

async function sendLocationPush(env, token, extra) {
  const jwt = await apnsJwt(env);
  const res = await fetch(`https://${env.APNS_HOST}/3/device/${token}`, {
    method: "POST",
    headers: {
      authorization: `bearer ${jwt}`,
      "apns-push-type": "location",
      "apns-topic": `${env.BUNDLE_ID}.location-query`,
      "apns-priority": "10",
    },
    body: JSON.stringify(extra),
  });
  if (!res.ok) console.log("APNs error", res.status, await res.text());
}

// ES256 JWT for APNs token auth. Apple allows reusing a token for up to an hour.
async function apnsJwt(env) {
  const enc = (obj) => b64url(new TextEncoder().encode(JSON.stringify(obj)));
  const header = enc({ alg: "ES256", kid: env.KEY_ID });
  const claims = enc({ iss: env.TEAM_ID, iat: Math.floor(Date.now() / 1000) });
  const pem = env.APNS_KEY_P8.replace(/-----[^-]+-----/g, "").replace(/\s+/g, "");
  const key = await crypto.subtle.importKey(
    "pkcs8",
    Uint8Array.from(atob(pem), (c) => c.charCodeAt(0)),
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"],
  );
  const sig = await crypto.subtle.sign(
    { name: "ECDSA", hash: "SHA-256" },
    key,
    new TextEncoder().encode(`${header}.${claims}`),
  );
  return `${header}.${claims}.${b64url(new Uint8Array(sig))}`;
}

function b64url(bytes) {
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}
