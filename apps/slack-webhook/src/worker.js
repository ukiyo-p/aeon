import { tracing } from "cloudflare:workers";
const encoder = new TextEncoder();

function describeLogMessage(stage, reason, fields) {
  const error = typeof fields.error === "string" ? fields.error.slice(0, 320) : "";
  switch (reason) {
    case "slack_request_started": return "Received an HTTP request at the Slack Events endpoint.";
    case "slack_payload_parsed": return "Parsed the incoming Slack Events API payload.";
    case "slack_missing_challenge": return "Slack URL verification was requested without a challenge value.";
    case "slack_challenge_accepted": return "Accepted Slack URL verification and returned the challenge.";
    case "slack_signature_verified": return "Verified the Slack request signature successfully.";
    case "slack_event_ignored": return "Ignored this Slack event because it is not an app mention.";
    case "slack_app_mention_accepted": return "Received a Slack app mention and started sender authorization.";
    case "slack_mention_received": return "The Slack app mention passed authorization and is ready for workflow dispatch.";
    case "slack_user_allowed": return "The Slack sender is included in the configured workflow-trigger allowlist.";
    case "slack_user_not_allowed": return "The Slack sender is not included in the configured workflow-trigger allowlist.";
    case "github_workflow_not_configured": return "No GitHub Actions workflow identifier is configured for this Worker.";
    case "workflow_dispatch_prepared": return "Prepared a GitHub Actions workflow dispatch request.";
    case "github_token_exchange_started": return "Building a signed GitHub App JWT and requesting an installation access token.";
    case "github_token_exchange_succeeded": return "GitHub accepted the App authentication and issued an installation access token.";
    case "github_token_exchange_failed": return error
      ? "GitHub App installation-token creation failed: " + error
      : "Could not create a GitHub App installation access token. Check the App private-key format and credentials.";
    case "github_workflow_dispatch_started": return "Submitting the configured workflow dispatch request to the GitHub Actions API.";
    case "github_workflow_dispatch_accepted": return "GitHub accepted the workflow dispatch request.";
    case "github_workflow_dispatch_rejected": return "GitHub rejected the workflow dispatch request.";
    case "github_dispatch_network_error": return "The request to GitHub failed before a dispatch response was received." + (error ? " Details: " + error : "");
    case "github_workflow_dispatched": return "GitHub confirmed receipt of the workflow dispatch request.";
    case "slack_to_github_workflow_complete": return "The Slack mention was processed and GitHub accepted the workflow dispatch.";
    case "slack_payload_acknowledged": return "Acknowledged a valid Slack payload that did not require a workflow dispatch.";
    case "slack_invalid_payload": return "The request body could not be parsed as a valid Slack Events API payload." + (error ? " Details: " + error : "");
    case "slack_user_not_allowed": return "The Slack sender is not authorized to trigger this workflow.";
    case "github_dispatch_rejected": return "GitHub rejected the workflow dispatch request.";
    default:
      return "Worker " + String(stage || "event").replace(/_/g, " ") + ": " +
        String(reason || "event processed").replace(/_/g, " ") + ".";
  }
}

function appLog(level, stage, reason, request, details = {}) {
  const active = tracing.getActiveSpan();
  const context = active?.spanContext();
  const {message: suppliedMessage, ...fields} = details;
  const message = typeof suppliedMessage === "string" && suppliedMessage.trim()
    ? suppliedMessage
    : describeLogMessage(stage, reason, fields);
  const record = {
    level,
    service: "slack-github-workflow",
    stage,
    reason,
    message,
    request_id: request.headers.get("cf-ray") || null,
    trace_id: context?.traceId || null,
    span_id: context?.spanId || null,
    ...fields
  };
  const line = JSON.stringify(record);
  if (level === "error") console.error(line);
  else if (level === "warn") console.warn(line);
  else console.log(line);
}

function diagnostic(stage, reason, request, details = {}) {
  appLog("warn", stage, reason, request, details);
}
async function verifySlackSignature(body, timestamp, signature, secret) {
  if (!timestamp) return {ok:false,reason:"slack_auth_missing_timestamp"};
  if (!signature) return {ok:false,reason:"slack_auth_missing_signature"};
  if (!/^v0=[a-f0-9]{64}$/i.test(signature)) return {ok:false,reason:"slack_auth_malformed_signature"};
  if (!secret) return {ok:false,reason:"slack_auth_secret_missing"};
  const seconds = Number(timestamp);
  if (!Number.isFinite(seconds)) return {ok:false,reason:"slack_auth_invalid_timestamp"};
  const ageSeconds = Math.round(Date.now()/1000-seconds);
  if (Math.abs(ageSeconds)>300) return {ok:false,reason:"slack_auth_timestamp_expired",age_seconds:ageSeconds};
  try {
    const key = await crypto.subtle.importKey("raw",encoder.encode(secret),{name:"HMAC",hash:"SHA-256"},false,["verify"]);
    const bytes = Uint8Array.from(signature.slice(3).match(/.{2}/g),x=>parseInt(x,16));
    const ok = await crypto.subtle.verify("HMAC",key,bytes,encoder.encode("v0:"+timestamp+":"+body));
    return ok ? {ok:true} : {ok:false,reason:"slack_auth_signature_mismatch",age_seconds:ageSeconds};
  } catch (error) {
    return {ok:false,reason:"slack_auth_verification_error",error:String(error?.message || error).slice(0,160)};
  }
}

async function tracedGitHubFetch(spanName, route, url, init, attributes = {}) {
  return tracing.enterSpan(spanName, async (span) => {
    const started = Date.now();
    const target = new URL(url);
    span.setAttributes({
      "app.outbound.system": "github",
      "server.address": target.hostname,
      "http.request.method": init?.method || "GET",
      "http.route": route,
      ...attributes
    });
    try {
      // Cloudflare automatically creates a child HTTP client span for fetch().
      const response = await fetch(url, init);
      span.setAttributes({
        "http.response.status_code": response.status,
        "github.request_id": response.headers.get("x-github-request-id") || "",
        "app.outbound.ok": response.ok
      });
      span.setStatus(response.ok
        ? {code:"ok"}
        : {code:"error", message:"GitHub API returned HTTP " + response.status});
      return response;
    } catch (error) {
      span.recordException(error);
      span.setStatus({code:"error", message:"GitHub outbound request failed"});
      throw error;
    } finally {
      span.setAttribute("app.outbound.duration_ms", Date.now() - started);
    }
  });
}

function concatBytes(...arrays) {
  const total = arrays.reduce((sum, item) => sum + item.length, 0);
  const result = new Uint8Array(total);
  let offset = 0;
  for (const item of arrays) { result.set(item, offset); offset += item.length; }
  return result;
}

function derLength(length) {
  if (length < 0x80) return Uint8Array.of(length);
  const bytes = [];
  let value = length;
  while (value > 0) { bytes.unshift(value & 0xff); value >>>= 8; }
  return Uint8Array.of(0x80 | bytes.length, ...bytes);
}

function derElement(tag, content) {
  return concatBytes(Uint8Array.of(tag), derLength(content.length), content);
}

function pkcs1ToPkcs8(pkcs1) {
  // PKCS#8 PrivateKeyInfo wrapper for the rsaEncryption algorithm.
  const version = Uint8Array.of(0x02, 0x01, 0x00);
  const rsaAlgorithm = Uint8Array.of(
    0x30, 0x0d,
    0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01,
    0x05, 0x00
  );
  const privateKeyOctets = derElement(0x04, pkcs1);
  return derElement(0x30, concatBytes(version, rsaAlgorithm, privateKeyOctets));
}

function decodeGitHubPrivateKey(value) {
  if (typeof value !== "string" || !value.trim()) {
    throw new Error("GitHub App private-key secret is empty or not a string.");
  }
  let normalized = value.trim()
    .replace(/\\r\\n/g, "\n")
    .replace(/\\n/g, "\n")
    .replace(/\\r/g, "\n")
    .replace(/\r\n?/g, "\n");
  normalized = normalized.replace(/^["']|["']$/g, "").trim();
  const match = normalized.match(/-----BEGIN ([A-Z0-9 ]+)-----([\s\S]*?)-----END \1-----/);
  if (!match) {
    throw new Error("GitHub App private-key secret is not a PEM block. Store the complete downloaded PEM, including its BEGIN and END lines.");
  }
  const label = match[1];
  if (label !== "PRIVATE KEY" && label !== "RSA PRIVATE KEY") {
    throw new Error("Unsupported GitHub App private-key PEM type: " + label + ". Expected PRIVATE KEY (PKCS#8) or RSA PRIVATE KEY (PKCS#1).");
  }
  const base64 = match[2].replace(/\s/g, "");
  if (!base64 || !/^[A-Za-z0-9+/]*={0,2}$/.test(base64) || base64.length % 4 === 1) {
    throw new Error("GitHub App private-key PEM contains invalid Base64 data. Check that the secret is complete and has not been altered.");
  }
  let binary;
  try {
    binary = atob(base64);
  } catch {
    throw new Error("GitHub App private-key PEM could not be Base64-decoded. Check the PEM contents and newline formatting.");
  }
  const decoded = Uint8Array.from(binary, char => char.charCodeAt(0));
  return label === "RSA PRIVATE KEY" ? pkcs1ToPkcs8(decoded) : decoded;
}

async function githubInstallationToken(env) {
  const now = Math.floor(Date.now()/1000);
  const issuer = String(env.GITHUB_APP_ID || "").trim();
  if (!issuer) throw new Error("GitHub App ID is not configured.");

  // Encode raw bytes as unpadded Base64URL (RFC 7515), without regex-sensitive
  // replacement of the Base64 alphabet.
  const base64UrlEncode = bytes => {
    let binary = "";
    for (let i = 0; i < bytes.length; i++) binary += String.fromCharCode(bytes[i]);
    return btoa(binary)
      .replaceAll("+", "-")
      .replaceAll("/", "_")
      .replace(/=+$/g, "");
  };
  const encodeJson = value => base64UrlEncode(encoder.encode(JSON.stringify(value)));

  const header = encodeJson({alg:"RS256",typ:"JWT"});
  const payload = encodeJson({iat:now-60,exp:now+540,iss:issuer});
  const keyBytes = decodeGitHubPrivateKey(env.GITHUB_APP_PRIVATE_KEY);
  let key;
  try {
    key = await crypto.subtle.importKey("pkcs8",keyBytes,{name:"RSASSA-PKCS1-v1_5",hash:"SHA-256"},false,["sign"]);
  } catch (error) {
    throw new Error("GitHub App private key was decoded but Web Crypto could not import it as an RSA PKCS#8 key. Verify that the configured PEM is the GitHub App private key. " + String(error?.message || error).slice(0,180));
  }

  const unsigned = header+"."+payload;
  const signatureBytes = new Uint8Array(await crypto.subtle.sign("RSASSA-PKCS1-v1_5",key,encoder.encode(unsigned)));
  const signature = base64UrlEncode(signatureBytes);
  const jwt = unsigned+"."+signature;

  // Refuse to send a malformed token; record only safe structural metadata.
  const segments = jwt.split(".");
  if (segments.length !== 3 || segments.some(segment => !/^[A-Za-z0-9_-]+$/.test(segment))) {
    throw new Error("Generated GitHub App JWT failed local Base64URL format validation.");
  }
  tracing.getActiveSpan()?.setAttributes({
    "github.jwt.segment_count":segments.length,
    "github.jwt.header_length":segments[0].length,
    "github.jwt.payload_length":segments[1].length,
    "github.jwt.signature_length":segments[2].length,
    "github.jwt.base64url_valid":true,
    "github.jwt.algorithm":"RS256",
    "github.jwt.issued_at":now-60,
    "github.jwt.expires_at":now+540
  });

  const response = await tracedGitHubFetch("github.installation_token.http","/app/installations/{installation_id}/access_tokens","https://api.github.com/app/installations/"+env.GITHUB_INSTALLATION_ID+"/access_tokens",{method:"POST",headers:{Authorization:"Bearer "+jwt,Accept:"application/vnd.github+json","X-GitHub-Api-Version":"2022-11-28","User-Agent":"slack-github-workflow-worker"}},{"github.operation":"installation_token_exchange"});
  if (!response.ok) {
    const excerpt = (await response.text()).slice(0,300);
    throw new Error("github_token_exchange_http_"+response.status+": "+excerpt);
  }
  const data = await response.json();
  if (!data?.token) throw new Error("GitHub installation-token response did not contain a token.");
  return data.token;
}
export default {
 async fetch(request, env) {
  const url = new URL(request.url);
  if (url.pathname !== "/slack/events") return new Response("Not found",{status:404});
  if (request.method !== "POST") return new Response("Method not allowed",{status:405});
  tracing.getActiveSpan()?.setAttributes({"app.route":url.pathname,"http.request.method":request.method,"cloudflare.ray_id":request.headers.get("cf-ray") || ""});
  const requestStartedAt = Date.now();
  appLog("info","request","slack_request_started",request,{method:request.method,path:url.pathname,content_type:request.headers.get("content-type") || null});
  const body = await request.text();
  let payload;
  const contentType = request.headers.get("Content-Type") || "";
  try {
    if (contentType.includes("application/x-www-form-urlencoded")) {
      const params = new URLSearchParams(body);
      payload = params.has("payload") ? JSON.parse(params.get("payload")) : Object.fromEntries(params);
    } else {
      payload = JSON.parse(body);
    }
  } catch (error) { diagnostic("payload","slack_invalid_payload",request,{error:String(error?.message || error).slice(0,160)}); return new Response("Bad JSON",{status:400}); }

  appLog("info","slack_payload","slack_payload_parsed",request,{payload_type:payload.type || null,event_id:payload.event_id || null,has_event:!!payload.event,body_bytes:body.length});

  // Slack's URL verification handshake is a challenge echo. Return it as plain text.
  // This is intentionally handled before signature verification so the URL can be
  // verified while placeholder secrets are configured. All operational callbacks
  // below still require a valid Slack signature.
  if (payload.type === "url_verification") {
    if (typeof payload.challenge !== "string" || !payload.challenge) { appLog("warn","url_verification","slack_missing_challenge",request); return new Response("Missing challenge",{status:400}); }
    appLog("info","url_verification","slack_challenge_accepted",request);
    return new Response(payload.challenge,{status:200,headers:{"Content-Type":"text/plain; charset=utf-8","Cache-Control":"no-store"}});
  }

  const verification = await verifySlackSignature(body,request.headers.get("X-Slack-Request-Timestamp"),request.headers.get("X-Slack-Signature"),env.SLACK_SIGNING_SECRET);
  if (!verification.ok) {
    diagnostic("slack_auth",verification.reason,request,{timestamp_present:Boolean(request.headers.get("X-Slack-Request-Timestamp")),signature_present:Boolean(request.headers.get("X-Slack-Signature")),...verification});
    return new Response("Unauthorized",{status:401});
  }

  appLog("info","slack_auth","slack_signature_verified",request,{payload_type:payload.type || null});

  if (payload.type === "event_callback") {
    const event = payload.event || {};
    if (event.type !== "app_mention") { appLog("info","event_filter","slack_event_ignored",request,{event_type:event.type || null,has_user:!!event.user,has_channel:!!event.channel}); return new Response("Ignored",{status:200}); }
    appLog("info","event_filter","slack_app_mention_accepted",request,{event_type:event.type,user:event.user || null,channel:event.channel || null,text_length:(event.text || "").length});
    const command = (event.text || "").trim();
    const allowed = (env.ALLOWED_SLACK_USER_IDS || "").split(",").map(x=>x.trim()).filter(Boolean);
    const userAllowed = !allowed.length || allowed.includes(event.user);
    appLog(userAllowed ? "info" : "warn","authorization",userAllowed ? "slack_user_allowed" : "slack_user_not_allowed",request,{slack_user:event.user || null,allowlist_configured:allowed.length>0,allowlist_size:allowed.length,authorization:"valid_slack_signature"});
    if (!userAllowed) { diagnostic("authorization","slack_user_not_allowed",request,{slack_user:event.user || null}); return new Response("Forbidden",{status:403}); }
    appLog("info","mention","slack_mention_received",request,{slack_user:event.user || null,channel:event.channel || null,text_length:command.length});
    const workflow = env.GITHUB_WORKFLOW_ID;
    if (!workflow) { appLog("error","configuration","github_workflow_not_configured",request); return new Response("Workflow not configured",{status:500}); }
    appLog("info","workflow","workflow_dispatch_prepared",request,{repository:env.GITHUB_OWNER+"/"+env.GITHUB_REPOSITORY,workflow,ref:env.GITHUB_REF || "main",slack_user:event.user || null,channel:event.channel || null});
    let token;
    const tokenStartedAt = Date.now();
    appLog("info","github_auth","github_token_exchange_started",request,{repository:env.GITHUB_OWNER+"/"+env.GITHUB_REPOSITORY});
    try { token = await githubInstallationToken(env); appLog("info","github_auth","github_token_exchange_succeeded",request,{duration_ms:Date.now()-tokenStartedAt}); } catch (error) { const detail=String(error?.message || error).slice(0,400); appLog("error","github_auth","github_token_exchange_failed",request,{message:"GitHub App authentication failed before workflow dispatch. "+detail,duration_ms:Date.now()-tokenStartedAt,error:detail}); diagnostic("github_auth","github_token_exchange_failed",request,{message:"GitHub App authentication failed while preparing the installation token. "+detail,error:detail}); return new Response("GitHub authentication failed",{status:502}); }
    appLog("info","github_dispatch","github_workflow_dispatch_started",request,{repository:env.GITHUB_OWNER+"/"+env.GITHUB_REPOSITORY,workflow,ref:env.GITHUB_REF || "main"});
    const dispatchStartedAt = Date.now();
    let dispatch;
    try { dispatch = await tracedGitHubFetch("github.workflow_dispatch.http","/repos/{owner}/{repo}/actions/workflows/{workflow_id}/dispatches","https://api.github.com/repos/"+encodeURIComponent(env.GITHUB_OWNER)+"/"+encodeURIComponent(env.GITHUB_REPOSITORY)+"/actions/workflows/"+encodeURIComponent(workflow)+"/dispatches",{method:"POST",headers:{Authorization:"Bearer "+token,Accept:"application/vnd.github+json","X-GitHub-Api-Version":"2022-11-28","Content-Type":"application/json","User-Agent":"slack-github-workflow-worker"},body:JSON.stringify({ref:env.GITHUB_REF || "main",inputs:{slack_user:event.user,slack_channel:event.channel,slack_text:command}})},{"github.operation":"workflow_dispatch","github.repository":env.GITHUB_OWNER+"/"+env.GITHUB_REPOSITORY,"github.workflow":workflow,"github.ref":env.GITHUB_REF || "main"});
    } catch (error) { appLog("error","github_dispatch","github_dispatch_network_error",request,{duration_ms:Date.now()-dispatchStartedAt,workflow,error:String(error?.message || error).slice(0,300)}); diagnostic("github_dispatch","github_dispatch_network_error",request,{error:String(error?.message || error).slice(0,300),workflow}); return new Response("GitHub dispatch failed",{status:502}); }
    appLog(dispatch.ok ? "info" : "error","github_dispatch",dispatch.ok ? "github_workflow_dispatch_accepted" : "github_workflow_dispatch_rejected",request,{http_status:dispatch.status,duration_ms:Date.now()-dispatchStartedAt,github_request_id:dispatch.headers.get("x-github-request-id"),workflow,ref:env.GITHUB_REF || "main"});
    if (!dispatch.ok) { const excerpt = (await dispatch.text()).slice(0,400); diagnostic("github_dispatch","github_dispatch_rejected",request,{http_status:dispatch.status,github_request_id:dispatch.headers.get("x-github-request-id"),response_excerpt:excerpt,workflow,ref:env.GITHUB_REF || "main"}); return new Response("GitHub dispatch failed",{status:502}); }
    appLog("info","github_dispatch","github_workflow_dispatched",request,{http_status:dispatch.status,github_request_id:dispatch.headers.get("x-github-request-id"),workflow,ref:env.GITHUB_REF || "main",slack_user:event.user || null,channel:event.channel || null});
    appLog("info","complete","slack_to_github_workflow_complete",request,{total_duration_ms:Date.now()-requestStartedAt,workflow,ref:env.GITHUB_REF || "main"});
    return new Response("Workflow dispatched",{status:200});
  }
  appLog("info","slack_payload","slack_payload_acknowledged",request,{payload_type:payload.type || null});
  return new Response("OK",{status:200});
 }
};