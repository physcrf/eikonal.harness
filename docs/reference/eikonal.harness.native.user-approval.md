# eikonal.harness.native.user-approval

> 由 `tools/reference.lisp` 从已加载的 image 生成（`do-external-symbols`
> + `sb-introspect` + `sb-mop` + `documentation`）；不要手改。

## EIKONAL.HARNESS.NATIVE.USER-APPROVAL

| 种类 | 名字 | 签名 / 槽 | 文档首行 |
| --- | --- | --- | --- |
| variable | `+approval-outcomes+` |  | Every outcome, for runtime normalization of answerer returns. |
| variable | `+approval-policies+` |  | Every policy, for option advertisement and runtime validation of untrusted input. |
| variable | `+approval-service-name+` |  | The name the approval service registers under, as a context key. |
| variable | `+approval-state-projection-definition+` |  | The host projection of the approval policy and the turn enclosure. |
| variable | `+approval-state-schema+` |  | The approval state: the session's override (or NIL) and whether a turn is open. |
| variable | `+config-schema+` |  | The plugin's configuration shape: the deployment's default policy. |
| variable | `+policy-context-name+` |  | The runtime-context entry the current policy is rendered into. |
| variable | `+policy-schema+` |  | The closed policy vocabulary as a schema. |
| generic | `approval-required-p` | (POLICY SAFETY) | Whether an action whose tool declares SAFETY needs a question under POLICY. |
| class | `approval-service` |  | The approval service, registered as the `approval' service. |
| generic | `approval-service-configuration` | (OBJECT) |  |
| generic | `approval-service-context` | (OBJECT) |  |
| function | `approval-service-effective-policy` | (SERVICE SESSION) | The approval policy in force for SESSION: its durable override, or SERVICE's |
| function | `approval-service-override-of` | (SERVICE SESSION) | Read SESSION's override without applying the configured default. |
| generic | `approval-service-projections` | (OBJECT) |  |
| function | `approval-service-request` | (SERVICE REQUEST) | Ask the composed answerers to decide one readonly same-process REQUEST. |
| function | `approval-service-set-policy` | (SERVICE AGENT POLICY) | Switch one live agent's policy and queue the transition for its next model step. |
| generic | `approval-service-system-prompt` | (OBJECT) |  |
| function | `approval-service-turn-open-p` | (SERVICE SESSION) | Whether SESSION has a turn open, the enclosure an approval pair needs. |
| condition | `invalid-approval-policy-error` |  | A policy outside the closed vocabulary was asked for. |
| function | `make-approval-service` | (&REST INITARGS) | Construct a APPROVAL-SERVICE from INITARGS. |
| function | `resolve-configuration` | (CONFIGURATION) | Validate CONFIGURATION, signalling the framework's validation condition. |
| function | `set-approval-policy` | (SESSION POLICY) | Append the sole durable representation of a session policy override. |
| generic | `tool-allowed-p` | (POLICY SAFETY) | Whether a call with SAFETY may run without a question under POLICY. |
| condition | `user-approval-error` |  | Base for every refusal the approval capability seam authors itself. |
| generic | `user-approval-error-code` | (CONDITION) |  |
| function | `validate-config` | (CONFIG) | Validate CONFIG against the service's schema. |

