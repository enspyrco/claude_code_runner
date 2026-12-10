import 'dart:io';

import 'package:checked_json/checked_json.dart';

import 'claude_message.dart';
import 'claude_code_process.dart';

/// What one run spent, as Claude Code reports it. [input], [cacheCreation]
/// and [cacheRead] together are the prompt the model read; [thinking] is
/// the part of [output] spent thinking; [contextWindow] is the model's
/// window. Each `int?` is null when Claude Code did not say it.
final class RunUsage {
  const RunUsage({
    required this.input,
    required this.cacheRead,
    required this.output,
    this.cacheCreation,
    this.thinking,
    this.contextWindow,
  });

  final int input;
  final int cacheRead;
  final int output;
  final int? cacheCreation;
  final int? thinking;
  final int? contextWindow;

  /// Every token of the prompt the model read, cached or not.
  int get prompt => input + (cacheCreation ?? 0) + cacheRead;
}

/// Whether a seat may be used, as a rate limit says.
enum RateLimitStatus {
  allowed,
  allowedWarning,
  rejected,

  /// A status this code has never seen.
  unknown,
}

/// One of a seat's usage windows.
enum RateLimitWindowKind {
  fiveHour,
  sevenDay,

  /// A window this code has never seen.
  unknown,
}

/// How much of one window is used: [utilisation] from 0 to 1, and when it
/// resets. Each is null when Claude Code did not say it.
final class RateLimitWindow {
  const RateLimitWindow({
    required this.status,
    required this.utilisation,
    required this.resetsAt,
  });

  final RateLimitStatus status;
  final double? utilisation;
  final DateTime? resetsAt;
}

/// A seat's rate limits as Claude Code's `rate_limit_event` gives them:
/// whether it may be used, by which window, when that window resets, and
/// each window it reported. A window is null when it was not reported:
/// a refusal has been seen to report the seven-day window alone.
final class RateLimits {
  const RateLimits({
    required this.status,
    required this.window,
    required this.resetsAt,
    required this.fiveHour,
    required this.sevenDay,
  });

  final RateLimitStatus status;
  final RateLimitWindowKind window;
  final DateTime? resetsAt;
  final RateLimitWindow? fiveHour;
  final RateLimitWindow? sevenDay;
}

/// How a whole answer ended.
enum AnswerStop {
  /// The model finished its turn.
  finished,

  /// A token limit or a full context stopped it partway. The run ends at
  /// the cut, before Claude Code asks the model to continue.
  cutOff,
}

/// One call the model proposed to an offered tool. Nothing ran.
final class ToolCall {
  const ToolCall({required this.id, required this.name, required this.input});

  final ToolCallId id;
  final ToolName name;
  final JsonObject input;
}

/// Why a run failed. The ones that are [isAlarm] mean a wall did not hold
/// as it should, not that Claude Code or the model had a bad moment.
enum FailureReason {
  heldClaudeExited('a held claude had exited before it was run'),
  claudeCodeExited('claude code exited'),
  stopped('the caller stopped the run'),
  toolsNeverListed('claude code exited before it asked for the tools'),
  mcpStatusUnsaid('claude code did not say which MCP tools it offers'),
  mcpServerNotConnected('the runner\'s MCP server did not connect in time'),
  otherMcpTools('claude code offers MCP tools other than those asked for'),
  otherMcpServers('claude code offers MCP servers other than the runner\'s'),
  otherToolsOffered('claude code offered tools other than those asked for'),
  otherToolsOfferedAfterAsking(
    'claude code offered tools other than those asked for, after the '
    'messages were written',
    isAlarm: true,
  ),
  initUnsaid('claude code did not say which tools it offers'),
  unexpectedAcknowledgement(
    'claude code acknowledged a message it was not waiting on',
  ),
  askedBeforeEveryMessage(
    'claude code asked the model before every message was written',
    isAlarm: true,
  ),
  askedAgainAfterTools(
    'the model called tools, and claude code asked the model again',
  ),
  toolNotOffered('the model called a tool that was not offered'),
  repeatedToolCall('a second tool call started in the same block'),
  askedToRunTool(
    'claude code asked the runner to run a tool, which it is never allowed',
    isAlarm: true,
  ),
  inputForUnseenCall('input arrived for a tool call never seen to start'),
  toolsWithoutToolUse('the model called tools but stopped for another reason'),
  replyRepairedAfterOverload(
    'the API overloaded mid-reply, and claude code repaired the reply in a '
    'way the runner does not follow',
  ),
  unreadableCallId('the model called a tool with an unreadable id'),
  unreadableInput('the model called a tool with unreadable input'),
  compacted('claude code summarised the conversation in place of it'),
  claudeCodeError('claude code reported an error'),
  notStarted('claude code did not start');

  const FailureReason(this.description, {this.isAlarm = false});

  final String description;
  final bool isAlarm;
}

/// How a run ended. [Failed] and [DeadlineHit] say whether the model was
/// asked yet: until the last message is written Claude Code has asked the
/// model nothing, so nothing has left the machine.
sealed class RunResult {
  const RunResult();
}

/// The model answered in whole: its [text], what it spent, how it stopped,
/// and the seat's [rateLimits] when Claude Code said them. [kept] is the
/// claude that answered, still running, when the run asked to keep it and
/// the answer [AnswerStop.finished]; its next run continues this
/// conversation.
final class Answered extends RunResult {
  const Answered({
    required this.text,
    required this.usage,
    required this.stop,
    this.rateLimits,
    this.kept,
  });

  final String text;
  final RunUsage? usage;
  final AnswerStop stop;
  final RateLimits? rateLimits;
  final AnsweredClaude? kept;
}

/// The model's message called offered tools, which did not run: Claude
/// Code asked to run them, was never answered, and was ended. [usage] has
/// no context window, which Claude Code says only at a whole answer.
/// [rateLimits] are null when Claude Code did not say them in the moment
/// the run waits for them after the message, and always under
/// [ClaudeCodeFlags.withoutSafeModeOrRestricted], where no wait is made:
/// there null means not asked, not that the seat had none.
final class ToolsProposed extends RunResult {
  const ToolsProposed({
    required this.text,
    required this.calls,
    required this.usage,
    this.rateLimits,
  });

  final String text;
  final List<ToolCall> calls;
  final RunUsage? usage;
  final RateLimits? rateLimits;
}

/// The seat is over its limit, so the model was never reached: Claude Code
/// said so with a rejecting rate limit, then an error. [rateLimits] say
/// which window and when it resets.
final class Refused extends RunResult {
  const Refused({required this.rateLimits, required this.why});

  final RateLimits rateLimits;
  final String why;
}

/// What the same conversation can expect if it is sent again. A fact about
/// the failure, not a retry policy: how long to wait, and how often to try,
/// is the caller's.
enum ApiFailureKind {
  /// It may succeed later: an overload, a server error, a rate limit, a
  /// lost connection.
  temporary,

  /// It fails until something outside the conversation changes: the
  /// sign-in, the account's billing or credits, the model, Claude Code
  /// itself, or the network.
  setup,

  /// It fails the same way until the conversation changes: too long,
  /// refused for its content, or malformed.
  conversation,

  /// Claude Code said too little to tell.
  unknown,
}

/// Claude Code's own broad category for an API failure, the `error` of
/// its message. It does not follow the HTTP error: a 529 overload comes as
/// [serverError], and a 403 as [authenticationFailed].
enum ApiErrorCategory {
  authenticationFailed('authentication_failed', ApiFailureKind.setup),
  oauthOrgNotAllowed('oauth_org_not_allowed', ApiFailureKind.setup),
  accountOnHold('account_on_hold', ApiFailureKind.setup),
  verificationRequired('verification_required', ApiFailureKind.setup),
  billingError('billing_error', ApiFailureKind.setup),
  rateLimit('rate_limit', ApiFailureKind.temporary),
  overloaded('overloaded', ApiFailureKind.temporary),
  invalidRequest('invalid_request', ApiFailureKind.conversation),
  modelNotFound('model_not_found', ApiFailureKind.setup),
  serverError('server_error', ApiFailureKind.temporary),
  maxOutputTokens('max_output_tokens', ApiFailureKind.conversation),
  cloudCredentialError('cloud_credential_error', ApiFailureKind.setup),

  /// Claude Code's own `unknown`, which it gives an ordinary 400.
  unknown('unknown', null),

  /// Not said, or a value this code has never seen.
  unrecognised(null, null);

  const ApiErrorCategory(this.wire, this.kind);

  /// How Claude Code spells it; null for [unrecognised].
  final String? wire;

  /// The kind every failure of this category is, or null when the category
  /// alone does not say.
  final ApiFailureKind? kind;

  static ApiErrorCategory parse(String? raw) =>
      values.firstWhere((c) => c.wire == raw, orElse: () => unrecognised);
}

/// The specific cause of an API failure, the `api_error` of Claude Code's
/// message. Claude Code's SDK schema documents it, marked internal, for
/// callers that key on the cause and not the text, and adds values over
/// time. Each says its [kind].
enum ApiErrorCause {
  /// The reply was cut at the output token limit, after up to three
  /// continuations.
  maxOutputTokens('max_output_tokens', ApiFailureKind.conversation),

  /// The organisation's data-loss-prevention policy refused the request.
  dlpRequestDenied('dlp_request_denied', ApiFailureKind.conversation),

  /// The API needs a newer Claude Code.
  claudeCodeVersionTooOld('claude_code_version_too_old', ApiFailureKind.setup),

  /// A server-side safety monitor blocked the model's response.
  safetyMonitorBlocked('safety_monitor_blocked', ApiFailureKind.conversation),

  /// A hook refused the request.
  hookDenied('hook_denied', ApiFailureKind.setup),

  /// The model refuses the effort level while thinking is off.
  effortRequiresThinking('effort_requires_thinking', ApiFailureKind.setup),

  /// The configured advisor model can't be paired with this model.
  advisorIncompatible('advisor_incompatible', ApiFailureKind.setup),

  /// The conversation's tool calls and results don't pair up.
  toolHistoryMismatch('tool_history_mismatch', ApiFailureKind.conversation),

  /// The context refilled to the limit after each compaction.
  autocompactThrashing('autocompact_thrashing', ApiFailureKind.conversation),

  /// A PDF is over the API's page or size limit.
  pdfTooLarge('pdf_too_large', ApiFailureKind.conversation),

  /// A PDF is encrypted.
  pdfPasswordProtected('pdf_password_protected', ApiFailureKind.conversation),

  /// A stored claude.ai login was held back by the administrator's
  /// settings; nothing was sent.
  storedLoginRefused('stored_login_refused', ApiFailureKind.setup),

  /// The macOS Keychain refused a write, so the refresh token was not sent.
  oauthRefreshStoreRefused('oauth_refresh_store_refused', ApiFailureKind.setup),

  /// The API refused an image or a document in the conversation.
  mediaRemoved('media_removed', ApiFailureKind.conversation),

  /// No response arrived before the first-byte deadline on any attempt.
  noResponse('no_response', ApiFailureKind.temporary),

  /// The API's TLS certificate comes from an untrusted authority, usually
  /// a TLS-inspecting proxy.
  tlsUntrustedCa('tls_untrusted_ca', ApiFailureKind.setup),

  /// A certificate's signature did not verify.
  tlsCertSignatureFailure('tls_cert_signature_failure', ApiFailureKind.setup),

  /// A proxy rewrote Amazon Bedrock's event stream.
  gatewayContentType('gateway_content_type', ApiFailureKind.setup),

  /// The API host could not be reached, or the connection was cut.
  connectionFailed('connection_failed', ApiFailureKind.temporary),

  /// Claude Code's own idle timer gave up on an open stream.
  streamIdleTimeout('stream_idle_timeout', ApiFailureKind.temporary),

  /// The machine slept through the wait for the response.
  computerSlept('computer_slept', ApiFailureKind.temporary),

  /// A third-party cloud provider refused the credentials or access.
  providerCredentials('provider_credentials', ApiFailureKind.setup),

  /// No one is signed in to the Cloud gateway; nothing was sent.
  gatewaySigninRequired('gateway_signin_required', ApiFailureKind.setup),

  /// The Cloud gateway session expired; nothing was sent.
  gatewaySessionExpired('gateway_session_expired', ApiFailureKind.setup),

  /// The organisation turned off API key sign-in, and the credential is
  /// an API key.
  apiKeyAuthDisabled('api_key_auth_disabled', ApiFailureKind.setup),

  /// `ANTHROPIC_API_KEY` belongs to a disabled organisation.
  orgDisabledCredential('org_disabled_credential', ApiFailureKind.setup),

  /// A credential or header value can't be sent as an HTTP header.
  invalidCredentialHeader('invalid_credential_header', ApiFailureKind.setup),

  /// The model runs on usage credits, and they are off or used up.
  modelRequiresUsageCredits(
    'model_requires_usage_credits',
    ApiFailureKind.setup,
  ),

  /// A request over 200K tokens of context needs usage credits.
  longContextCreditsRequired(
    'long_context_credits_required',
    ApiFailureKind.setup,
  ),

  /// The prompt to confirm usage credits went unanswered; nothing was sent.
  consentUnanswered('consent_unanswered', ApiFailureKind.setup),

  /// The model had to be switched, and the model policy allows no other.
  noAllowedFallback('no_allowed_fallback', ApiFailureKind.setup),

  /// The model had to be switched, and `CLAUDE_CODE_NO_MODEL_FALLBACK`
  /// forbids it.
  modelSubstitutionDisabled(
    'model_substitution_disabled',
    ApiFailureKind.setup,
  ),

  /// The organisation may not send a field of the request.
  fieldNotGranted('field_not_granted', ApiFailureKind.setup),

  /// The account's usage limit or spend cap; a run sees this as [Refused].
  usageLimitReached('usage_limit_reached', ApiFailureKind.temporary),

  /// The model ended its turn with no text, three times.
  emptyCompletion('empty_completion', ApiFailureKind.conversation),

  /// The model stopped for a tool call and held none, until the retries ran
  /// out.
  malformedToolUseExhausted(
    'malformed_tool_use_exhausted',
    ApiFailureKind.conversation,
  ),

  /// A cloud session restarted unattended as often as allowed in 24 hours.
  unattendedStartLimit('unattended_start_limit', ApiFailureKind.temporary),

  /// A cloud session could not check whether it may restart unattended.
  unattendedStartUnconfirmed(
    'unattended_start_unconfirmed',
    ApiFailureKind.temporary,
  ),

  /// The turn's own text is over the model's largest context window;
  /// nothing was sent.
  messageOverContextLimit(
    'message_over_context_limit',
    ApiFailureKind.conversation,
  ),

  /// The firewall in front of the API refused the network location.
  networkEdgeBlocked('network_edge_blocked', ApiFailureKind.setup),

  /// `ANTHROPIC_PROFILE` names a profile with no usable credential.
  namedProfileUnusable('named_profile_unusable', ApiFailureKind.setup);

  const ApiErrorCause(this.wire, this.kind);

  /// How Claude Code spells it.
  final String wire;

  final ApiFailureKind kind;

  /// The cause Claude Code spelled [raw], or null for a value this code has
  /// never seen, which Claude Code's schema says to treat as absent.
  static ApiErrorCause? parse(String raw) {
    for (final cause in values) {
      if (cause.wire == raw) return cause;
    }
    return null;
  }
}

/// Claude Code asked the API, and the API failed in a way Claude Code's
/// own retries did not fix: Claude Code said so with a message of its own,
/// then an error. [why] is its text, which may change between versions;
/// [category], [cause] and [status] are what to key on.
final class ApiFailed extends RunResult {
  const ApiFailed({
    required this.category,
    required this.cause,
    required this.status,
    required this.why,
    required this.asked,
  });

  final ApiErrorCategory category;

  /// Null when Claude Code gave no cause, as for a plain HTTP error, or one
  /// this code has never seen.
  final ApiErrorCause? cause;

  /// The HTTP status, when there was one.
  final int? status;
  final String why;

  /// Whether the last message had been written. Some failures are raised
  /// before any request is sent.
  final bool asked;

  /// Read from [cause] first, then [category], then [status].
  ApiFailureKind get kind =>
      cause?.kind ??
      category.kind ??
      switch (status) {
        429 || int() && >= 500 && < 600 => ApiFailureKind.temporary,
        401 || 403 => ApiFailureKind.setup,
        400 || 413 => ApiFailureKind.conversation,
        _ => ApiFailureKind.unknown,
      };
}

/// The run failed for [reason], [why] saying more.
final class Failed extends RunResult {
  const Failed({required this.reason, required this.why, required this.asked});

  final FailureReason reason;
  final String why;
  final bool asked;
}

/// The run was still going at its [deadline], and was killed.
final class DeadlineHit extends RunResult {
  const DeadlineHit({required this.deadline, required this.asked});

  final Duration deadline;
  final bool asked;
}

/// How a run ended: its [result]; the tools Claude Code's init listed, or
/// null when it never said; and the folder the claude kept its home,
/// config and system prompt in when it could not be deleted after, so
/// something of the run is still on disk.
typedef RunEnded = ({
  RunResult result,
  List<String>? initTools,
  Directory? folderLeft,
});
