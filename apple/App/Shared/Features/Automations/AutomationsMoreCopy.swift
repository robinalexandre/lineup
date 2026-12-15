import Foundation
import HubCore
import HubDesign

/// The words the later Automations features add (GitHub events, a precheck, a session to
/// continue, a grace, templates, what a run left): one small table per language, here beside the
/// code that shows them. The hub sends names and codes only; every sentence is the app's.
enum AutomationsMoreCopy {
    enum Key: String {
        case template, templateNone, targetContinue, sessionID, sessionIDHelp
        case githubTrigger, event, filterRepo, filterBranch, filterLabel, filterMine, filtersHelp, githubHelp
        case grace, graceNever, graceHelp, precheck, precheckHelp, precheckAccept, precheckIn
        case skippedPrecheck, precheckNotAccepted, lastReply, mine, repository, usageHelp
        case tokens, tokensCost
        case eventPrOpened, eventPrReady, eventPrMerged, eventPrClosed, eventPrConflicted, eventCheckPassed
        case eventReviewSubmitted, eventReviewRequested, eventIssueOpened, eventIssueAssigned
        case eventIssueMentioned, eventDeploymentFinished
        case templateDependencyBump, templateFlakySweep, templatePrReview, templateReleaseNotes
    }

    private static var language: String {
        switch Locale.hub.language.languageCode?.identifier {
        case "fr": "fr"
        case "es": "es"
        case "zh": "zh"
        default: "en"
        }
    }

    static func string(_ key: Key) -> String {
        tables[language]?[key] ?? tables["en"]?[key] ?? key.rawValue
    }

    /// A sentence with `%@` or `%d` slots, filled in order.
    static func string(_ key: Key, _ arguments: CVarArg...) -> String {
        String(format: string(key), locale: .hub, arguments: arguments)
    }

    static func event(_ event: AutomationGithubEvent) -> String {
        switch event {
        case .prOpened: string(.eventPrOpened)
        case .prReady: string(.eventPrReady)
        case .prMerged: string(.eventPrMerged)
        case .prClosed: string(.eventPrClosed)
        case .prConflicted: string(.eventPrConflicted)
        case .checkPassed: string(.eventCheckPassed)
        case .reviewSubmitted: string(.eventReviewSubmitted)
        case .reviewRequested: string(.eventReviewRequested)
        case .issueOpened: string(.eventIssueOpened)
        case .issueAssigned: string(.eventIssueAssigned)
        case .issueMentioned: string(.eventIssueMentioned)
        case .deploymentFinished: string(.eventDeploymentFinished)
        }
    }

    /// The template's name in the app's words, else the hub's own.
    static func templateName(_ template: AutomationTemplate) -> String {
        switch template.id {
        case "dependency_bump": string(.templateDependencyBump)
        case "flaky_sweep": string(.templateFlakySweep)
        case "pr_review": string(.templatePrReview)
        case "release_notes": string(.templateReleaseNotes)
        default: template.name
        }
    }

    /// "A pull request is merged · repository me/widgets · main · label agent · mine".
    static func githubTrigger(
        _ event: AutomationGithubEvent, repo: String?, branch: String?, label: String?, authorMe: Bool
    ) -> String {
        [
            Self.event(event), repo.map { string(.repository, $0) }, branch,
            label.map { AutomationsCopy.string("automations.run.label \($0)") }, authorMe ? string(.mine) : nil,
        ]
        .compactMap { $0 }.joined(separator: " · ")
    }

    /// "12 345 tokens, about $0.12 at the API's prices".
    static func usage(_ usage: AutomationRunUsage) -> String {
        let tokens = usage.tokens.formatted(.number.locale(.hub))
        guard let cost = usage.costUSD else { return string(.tokens, tokens) }
        return string(.tokensCost, tokens, cost.formatted(.currency(code: "USD").locale(.hub)))
    }

    private static let tables: [String: [Key: String]] = [
        "en": [
            .template: "Start from a template", .templateNone: "None",
            .targetContinue: "Continue a session you already have", .sessionID: "Session id",
            .sessionIDHelp: "The prompt goes into that session as a message, under the same rules as one you type.",
            .githubTrigger: "Something happens on GitHub", .event: "Event",
            .filterRepo: "Repository (owner/name)", .filterBranch: "Branch", .filterLabel: "Label",
            .filterMine: "Only what I wrote",
            .filtersHelp: "Filters are optional: empty means any. A filter the source cannot answer is not met.",
            .githubHelp: "The repository must be followed on the hub; deployments and “ready for review” come from GitHub’s webhook.",
            .grace: "Grace after a delay (minutes)", .graceNever: "A missed time is not caught up",
            .graceHelp: "A missed time (a restart) still starts within this. 0 never catches up. Default %d, at most %d.",
            .precheck: "Precheck (optional)",
            .precheckHelp: "A command the computer runs in the folder before each automatic run; when it fails, the run is skipped. “Run now” ignores it. It only runs once you accepted it on the computer.",
            .precheckAccept: "Accept it on the computer: session_remote.py precheck %@ --accept %@",
            .precheckIn: "Precheck",
            .skippedPrecheck: "Skipped by its precheck", .precheckNotAccepted: "Precheck not accepted on the computer yet",
            .lastReply: "End of the agent’s last reply", .mine: "mine", .repository: "repository %@",
            .usageHelp: "The whole session’s tokens; the price is an estimate.",
            .tokens: "%@ tokens", .tokensCost: "%@ tokens, about %@ at the API’s prices",
            .eventPrOpened: "A pull request is opened", .eventPrReady: "A pull request is ready for review",
            .eventPrMerged: "A pull request is merged", .eventPrClosed: "A pull request is closed",
            .eventPrConflicted: "A pull request gets a conflict", .eventCheckPassed: "A pull request’s checks pass",
            .eventReviewSubmitted: "A review is submitted", .eventReviewRequested: "A review is requested of you",
            .eventIssueOpened: "An issue is opened", .eventIssueAssigned: "An issue is assigned to you",
            .eventIssueMentioned: "You are mentioned on an issue", .eventDeploymentFinished: "A deployment finishes",
            .templateDependencyBump: "Nightly dependency bump", .templateFlakySweep: "Weekly flaky-test sweep",
            .templatePrReview: "Daily PR review", .templateReleaseNotes: "Release notes draft",
        ],
        "fr": [
            .template: "Partir d’un modèle", .templateNone: "Aucun",
            .targetContinue: "Continuer une session que tu as déjà", .sessionID: "Identifiant de la session",
            .sessionIDHelp: "Le prompt entre dans cette session comme un message, avec les mêmes règles que celui que tu tapes.",
            .githubTrigger: "Quelque chose arrive sur GitHub", .event: "Événement",
            .filterRepo: "Dépôt (owner/name)", .filterBranch: "Branche", .filterLabel: "Étiquette",
            .filterMine: "Seulement ce que j’ai écrit",
            .filtersHelp: "Les filtres sont facultatifs : vide veut dire n’importe lequel. Un filtre que la source ne peut pas trancher n’est pas rempli.",
            .githubHelp: "Le dépôt doit être suivi sur le hub ; les déploiements et « prête à relire » viennent du webhook de GitHub.",
            .grace: "Rattrapage après un retard (minutes)", .graceNever: "Une heure manquée n’est pas rattrapée",
            .graceHelp: "Une heure manquée (un redémarrage) démarre encore dans ce délai. 0 : jamais rattrapée. Par défaut %d, au plus %d.",
            .precheck: "Vérification préalable (facultatif)",
            .precheckHelp: "Une commande que l’ordinateur lance dans le dossier avant chaque exécution automatique ; si elle échoue, l’exécution est sautée. « Lancer maintenant » l’ignore. Elle ne tourne qu’une fois acceptée sur l’ordinateur.",
            .precheckAccept: "À accepter sur l’ordinateur : session_remote.py precheck %@ --accept %@",
            .precheckIn: "Vérification préalable",
            .skippedPrecheck: "Sautée par sa vérification préalable",
            .precheckNotAccepted: "Vérification préalable pas encore acceptée sur l’ordinateur",
            .lastReply: "Fin de la dernière réponse de l’agent", .mine: "les miens", .repository: "dépôt %@",
            .usageHelp: "Les jetons de toute la session ; le prix est une estimation.",
            .tokens: "%@ jetons", .tokensCost: "%@ jetons, environ %@ aux tarifs de l’API",
            .eventPrOpened: "Une pull request est ouverte", .eventPrReady: "Une pull request est prête à relire",
            .eventPrMerged: "Une pull request est fusionnée", .eventPrClosed: "Une pull request est fermée",
            .eventPrConflicted: "Une pull request a un conflit",
            .eventCheckPassed: "Les vérifications d’une pull request passent",
            .eventReviewSubmitted: "Une relecture est envoyée", .eventReviewRequested: "On te demande une relecture",
            .eventIssueOpened: "Une issue est ouverte", .eventIssueAssigned: "Une issue t’est assignée",
            .eventIssueMentioned: "Tu es mentionné dans une issue", .eventDeploymentFinished: "Un déploiement se termine",
            .templateDependencyBump: "Mise à jour nocturne des dépendances",
            .templateFlakySweep: "Chasse hebdomadaire aux tests instables",
            .templatePrReview: "Revue quotidienne des PR", .templateReleaseNotes: "Brouillon de notes de version",
        ],
        "es": [
            .template: "Partir de una plantilla", .templateNone: "Ninguna",
            .targetContinue: "Continuar una sesión que ya tienes", .sessionID: "Identificador de la sesión",
            .sessionIDHelp: "El prompt entra en esa sesión como un mensaje, con las mismas reglas que uno que escribes tú.",
            .githubTrigger: "Algo pasa en GitHub", .event: "Evento",
            .filterRepo: "Repositorio (owner/name)", .filterBranch: "Rama", .filterLabel: "Etiqueta",
            .filterMine: "Solo lo que he escrito yo",
            .filtersHelp: "Los filtros son opcionales: vacío es cualquiera. Un filtro que la fuente no puede responder no se cumple.",
            .githubHelp: "El repositorio debe estar seguido en el hub; los despliegues y «listo para revisar» llegan por el webhook de GitHub.",
            .grace: "Margen tras un retraso (minutos)", .graceNever: "Una hora perdida no se recupera",
            .graceHelp: "Una hora perdida (un reinicio) aún arranca dentro de este margen. 0: nunca se recupera. Por defecto %d, como máximo %d.",
            .precheck: "Comprobación previa (opcional)",
            .precheckHelp: "Un comando que el ordenador ejecuta en la carpeta antes de cada ejecución automática; si falla, se salta la ejecución. «Ejecutar ahora» lo ignora. Solo corre una vez aceptado en el ordenador.",
            .precheckAccept: "A aceptar en el ordenador: session_remote.py precheck %@ --accept %@",
            .precheckIn: "Comprobación previa",
            .skippedPrecheck: "Saltada por su comprobación previa",
            .precheckNotAccepted: "Comprobación previa aún no aceptada en el ordenador",
            .lastReply: "Final de la última respuesta del agente", .mine: "lo mío", .repository: "repositorio %@",
            .usageHelp: "Los tokens de toda la sesión; el precio es una estimación.",
            .tokens: "%@ tokens", .tokensCost: "%@ tokens, unos %@ a las tarifas de la API",
            .eventPrOpened: "Se abre una pull request", .eventPrReady: "Una pull request queda lista para revisar",
            .eventPrMerged: "Se fusiona una pull request", .eventPrClosed: "Se cierra una pull request",
            .eventPrConflicted: "Una pull request tiene un conflicto",
            .eventCheckPassed: "Pasan los checks de una pull request",
            .eventReviewSubmitted: "Se envía una revisión", .eventReviewRequested: "Te piden una revisión",
            .eventIssueOpened: "Se abre un issue", .eventIssueAssigned: "Te asignan un issue",
            .eventIssueMentioned: "Te mencionan en un issue", .eventDeploymentFinished: "Termina un despliegue",
            .templateDependencyBump: "Actualización nocturna de dependencias",
            .templateFlakySweep: "Revisión semanal de tests inestables",
            .templatePrReview: "Revisión diaria de PR", .templateReleaseNotes: "Borrador de notas de versión",
        ],
        "zh": [
            .template: "从模板开始", .templateNone: "不用模板",
            .targetContinue: "继续一个已有会话", .sessionID: "会话编号",
            .sessionIDHelp: "提示会作为一条消息发进这个会话，与你自己发消息的规则相同。",
            .githubTrigger: "GitHub 上发生某件事", .event: "事件",
            .filterRepo: "仓库（owner/name）", .filterBranch: "分支", .filterLabel: "标签",
            .filterMine: "只看我写的",
            .filtersHelp: "筛选是可选的：留空表示任何值。来源给不出的信息不算符合。",
            .githubHelp: "需要在 hub 上关注该仓库；部署和“可以评审”来自 GitHub 的 webhook。",
            .grace: "错过时间后的补跑期限（分钟）", .graceNever: "错过就不补跑",
            .graceHelp: "错过的时间在此期限内仍会启动（重启之类）。0 表示从不补跑，默认 %d，最多 %d。",
            .precheck: "预检命令（可选）",
            .precheckHelp: "电脑在文件夹里、每次自动运行之前执行的命令；它失败，这次运行就跳过。“立即运行”会忽略它。你要先在那台电脑上接受它才会执行。",
            .precheckAccept: "请在电脑上接受：session_remote.py precheck %@ --accept %@",
            .precheckIn: "预检",
            .skippedPrecheck: "被预检跳过", .precheckNotAccepted: "预检还没在电脑上被接受",
            .lastReply: "智能体最后一条回复的结尾", .mine: "我写的", .repository: "仓库 %@",
            .usageHelp: "整个会话的用量；价格只是估算。",
            .tokens: "%@ 个 token", .tokensCost: "%@ 个 token，按 API 价格约 %@",
            .eventPrOpened: "拉取请求被打开", .eventPrReady: "拉取请求可以评审", .eventPrMerged: "拉取请求被合并",
            .eventPrClosed: "拉取请求被关闭", .eventPrConflicted: "拉取请求出现合并冲突",
            .eventCheckPassed: "拉取请求的检查通过", .eventReviewSubmitted: "有人提交了评审",
            .eventReviewRequested: "有人请你评审", .eventIssueOpened: "议题被打开",
            .eventIssueAssigned: "议题被分配给你", .eventIssueMentioned: "议题里提到了你",
            .eventDeploymentFinished: "部署结束",
            .templateDependencyBump: "每晚更新依赖", .templateFlakySweep: "每周排查不稳定测试",
            .templatePrReview: "每日 PR 评审", .templateReleaseNotes: "发布说明草稿",
        ],
    ]
}
