import { tracing } from "cloudflare:workers";
import { getGitHubInstallationOctokit } from "./github-app.js";
import { buildSlackRepositoryDispatch } from "./dispatch.js";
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
    case "slack_empty_message": return "Ignored this Slack app mention because it has no message text.";
    case "slack_app_mention_accepted": return "Received a Slack app mention and started sender authorization.";
    case "slack_mention_received": return "The Slack app mention passed authorization and is ready for repository dispatch.";
    case "slack_user_allowed": return "The Slack sender is included in the configured dispatch allowlist.";
    case "slack_user_not_allowed": return "The Slack sender is not included in the configured dispatch allowlist.";
    case "github_repository_not_configured": return "No GitHub owner/repository is configured for this Worker.";
    case "repository_dispatch_prepared": return "Prepared a GitHub repository_dispatch request.";
    case "github_app_client_created": return "Created the Octokit client for the configured GitHub App installation.";
    case "github_app_client_failed": return "Could not initialize the Octokit GitHub App client.";
    case "github_token_exchange_started": return "Octokit is requesting an installation access token for the GitHub App.";
    case "github_token_exchange_succeeded": return "Octokit obtained an installation access token from GitHub.";
    case "github_token_exchange_failed": return error
      ? "GitHub App installation-token creation failed: " + error
      : "Could not create a GitHub App installation access token. Check the App private-key format and credentials.";
    case "github_repository_dispatch_started": return "Submitting the repository_dispatch request to the GitHub API.";
    case "github_repository_dispatch_accepted": return "GitHub accepted the repository_dispatch request.";
    case "github_repository_dispatch_rejected": return "GitHub rejected the repository_dispatch request.";
    case "github_dispatch_network_error": return "The request to GitHub failed before a dispatch response was received." + (error ? " Details: " + error : "");
    case "github_repository_dispatched": return "GitHub confirmed receipt of the repository_dispatch request.";
    case "slack_to_github_dispatch_complete": return "The Slack mention was processed and GitHub accepted the repository_dispatch.";
    case "slack_payload_acknowledged": return "Acknowledged a valid Slack payload that did not require a repository dispatch.";
    case "slack_invalid_payload": return "The request body could not be parsed as a valid Slack Events API payload." + (error ? " Details: " + error : "");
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

function githubHeader(headers, name) {
  if (!headers) return null;
  return headers[name] || headers.get?.(name) || null;
}

function githubErrorDetail(error) {
  const data = error?.response?.data;
  if (data !== undefined) {
    try { return JSON.stringify(data).slice(0, 320); } catch {}
  }
  return String(error?.message || error).slice(0, 320);
}

async function tracedGitHubRequest(spanName, route, operation, attributes = {}) {
  return tracing.enterSpan(spanName, async (span) => {
    const started = Date.now();
    span.setAttributes({
      "app.outbound.system": "github",
      "server.address": "api.github.com",
      "http.request.method": "POST",
      "http.route": route,
      ...attributes
    });
    try {
      const result = await operation();
      const status = Number(result?.status || 0);
      const requestId = githubHeader(result?.headers, "x-github-request-id");
      span.setAttributes({
        ...(status ? { "http.response.status_code": status } : {}),
        "github.request_id": requestId || "",
        "app.outbound.ok": true
      });
      span.setStatus({ code: "ok" });
      return result;
    } catch (error) {
      const status = Number(error?.status || error?.response?.status || 0);
      const requestId = githubHeader(error?.response?.headers, "x-github-request-id");
      span.setAttributes({
        ...(status ? { "http.response.status_code": status } : {}),
        "github.request_id": requestId || "",
        "app.outbound.ok": false
      });
      span.recordException(error);
      span.setStatus({
        code: "error",
        message: status ? "GitHub API returned HTTP " + status : "GitHub outbound request failed"
      });
      throw error;
    } finally {
      span.setAttribute("app.outbound.duration_ms", Date.now() - started);
    }
  });
}

function githubRequestId(result) {
  return githubHeader(result?.headers, "x-github-request-id");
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
    if (!command) { appLog("info","event_filter","slack_empty_message",request,{slack_user:event.user || null,channel:event.channel || null}); return new Response("Ignored",{status:200}); }
    if (!env.GITHUB_OWNER || !env.GITHUB_REPOSITORY) { appLog("error","configuration","github_repository_not_configured",request); return new Response("Repository not configured",{status:500}); }
    const dispatchPayload = buildSlackRepositoryDispatch(event,payload.event_id);
    appLog("info","dispatch","repository_dispatch_prepared",request,{repository:env.GITHUB_OWNER+"/"+env.GITHUB_REPOSITORY,event_type:dispatchPayload.event_type,slack_user:event.user || null,channel:event.channel || null});
    let octokit;
    try {
      octokit = await getGitHubInstallationOctokit(env);
      appLog("info","github_auth","github_installation_client_created",request,{repository:env.GITHUB_OWNER+"/"+env.GITHUB_REPOSITORY});
    } catch (error) {
      const detail = githubErrorDetail(error);
      appLog("error","github_auth","github_app_client_failed",request,{message:"Could not initialize the GitHub App installation client. "+detail,error:detail});
      diagnostic("github_auth","github_app_client_failed",request,{error:detail});
      return new Response("GitHub authentication configuration failed",{status:502});
    }

    const tokenStartedAt = Date.now();
    appLog("info","github_auth","github_token_exchange_started",request,{repository:env.GITHUB_OWNER+"/"+env.GITHUB_REPOSITORY});
    try {
      await tracedGitHubRequest(
        "github.installation_token.http",
        "/app/installations/{installation_id}/access_tokens",
        () => octokit.auth({type:"installation",installationId:Number(env.GITHUB_INSTALLATION_ID)}),
        {"github.operation":"installation_token_exchange"}
      );
      appLog("info","github_auth","github_token_exchange_succeeded",request,{duration_ms:Date.now()-tokenStartedAt});
    } catch (error) {
      const detail = githubErrorDetail(error);
      appLog("error","github_auth","github_token_exchange_failed",request,{message:"GitHub App authentication failed before repository dispatch. "+detail,duration_ms:Date.now()-tokenStartedAt,error:detail,http_status:error?.status || null});
      diagnostic("github_auth","github_token_exchange_failed",request,{message:"GitHub App authentication failed while preparing the installation token. "+detail,error:detail,http_status:error?.status || null});
      return new Response("GitHub authentication failed",{status:502});
    }

    appLog("info","github_dispatch","github_repository_dispatch_started",request,{repository:env.GITHUB_OWNER+"/"+env.GITHUB_REPOSITORY,event_type:dispatchPayload.event_type});
    const dispatchStartedAt = Date.now();
    let dispatch;
    try {
      dispatch = await tracedGitHubRequest(
        "github.repository_dispatch.http",
        "/repos/{owner}/{repo}/dispatches",
        () => octokit.request("POST /repos/{owner}/{repo}/dispatches",{
          owner:env.GITHUB_OWNER,
          repo:env.GITHUB_REPOSITORY,
          ...dispatchPayload
        }),
        {
          "github.operation":"repository_dispatch",
          "github.repository":env.GITHUB_OWNER+"/"+env.GITHUB_REPOSITORY,
          "github.event_type":dispatchPayload.event_type
        }
      );
    } catch (error) {
      const detail = githubErrorDetail(error);
      const status = Number(error?.status || error?.response?.status || 0);
      const reason = status ? "github_repository_dispatch_rejected" : "github_dispatch_network_error";
      appLog("error","github_dispatch",reason,request,{duration_ms:Date.now()-dispatchStartedAt,event_type:dispatchPayload.event_type,http_status:status || null,error:detail});
      diagnostic("github_dispatch",reason,request,{error:detail,event_type:dispatchPayload.event_type,http_status:status || null});
      return new Response("GitHub dispatch failed",{status:502});
    }
    appLog("info","github_dispatch","github_repository_dispatch_accepted",request,{http_status:dispatch.status,duration_ms:Date.now()-dispatchStartedAt,github_request_id:githubRequestId(dispatch),event_type:dispatchPayload.event_type});
    appLog("info","github_dispatch","github_repository_dispatched",request,{http_status:dispatch.status,github_request_id:githubRequestId(dispatch),event_type:dispatchPayload.event_type,slack_user:event.user || null,channel:event.channel || null});
    appLog("info","complete","slack_to_github_dispatch_complete",request,{total_duration_ms:Date.now()-requestStartedAt,event_type:dispatchPayload.event_type});
    return new Response("Dispatch sent",{status:200});
  }
  appLog("info","slack_payload","slack_payload_acknowledged",request,{payload_type:payload.type || null});
  return new Response("OK",{status:200});
 }
};