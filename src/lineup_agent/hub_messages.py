"""The hub's error messages in the app's languages (docs/hub-api.md §1): an error's
``detail`` is written in English where it is raised, and answered in the caller's language
(``?lang=`` or ``Accept-Language``) when this catalogue knows it.

A message with values in it (a host, a provider's name) is a template: ``{}`` stands for
each value, which is translated in turn when it is itself a message of the catalogue ("The
sign-in could not start: github.com could not be resolved"). A message the catalogue does
not know is answered in English, as before; tests/test_hub_messages.py keeps every message
of the screens the app shows them on (Features, Accounts, followed repositories) in it.
"""

from __future__ import annotations

import re
from functools import cache

LANGUAGES = ("fr", "es", "zh")

# English -> (fr, es, zh). Keep "{}" where the English has a value.
MESSAGES: dict[str, tuple[str, str, str]] = {
    # The test of a model: what its provider answered (§36).
    "This key isn't accepted.": (
        "Cette clé n'est pas acceptée.",
        "Esta clave no se acepta.",
        "此密钥未被接受。",
    ),
    "The provider answered {}.": (
        "Le fournisseur a répondu {}.",
        "El proveedor ha respondido {}.",
        "提供商返回了 {}。",
    ),
    "This key isn't accepted. The provider says: {}": (
        "Cette clé n'est pas acceptée. Le fournisseur dit : {}",
        "Esta clave no se acepta. El proveedor dice: {}",
        "此密钥未被接受。提供商的说明：{}",
    ),
    "The provider answered {}. It says: {}": (
        "Le fournisseur a répondu {}. Il dit : {}",
        "El proveedor ha respondido {}. Dice: {}",
        "提供商返回了 {}。它的说明：{}",
    ),
    "The model server can't be reached: {}": (
        "Le serveur du modèle est injoignable : {}",
        "No se puede contactar con el servidor del modelo: {}",
        "无法连接到模型服务器：{}",
    ),
    # Asking a computer to run what the hub signs (§6.2).
    "for is a computer's sync name, such as mac.": (
        "for est le nom de synchro d'un ordinateur, comme mac.",
        "for es el nombre de sincronización de un ordenador, como mac.",
        "for 是电脑的同步名称，例如 mac。",
    ),
    "{} already runs what the hub signs.": (
        "{} lance déjà ce que le hub signe.",
        "{} ya ejecuta lo que el hub firma.",
        "{} 已在运行 hub 签名的内容。",
    ),
    "No such request waiting.": (
        "Aucune demande de ce nom n'attend.",
        "No hay ninguna solicitud así pendiente.",
        "没有这样的待处理请求。",
    ),
    "The computer already answered this request.": (
        "L'ordinateur a déjà répondu à cette demande.",
        "El ordenador ya respondió a esta solicitud.",
        "电脑已回复此请求。",
    ),
    # The user's proof on an action's card (§2.12, §20.5).
    "This action needs your proof, on its own card.": (
        "Cette action demande une preuve que c'est toi, sur sa propre carte.",
        "Esta acción necesita una prueba de que eres tú, en su propia tarjeta.",
        "此操作需要在其卡片上验证是你本人。",
    ),
    "This proof is wrong, expired or already used.": (
        "Cette preuve est fausse, expirée ou déjà utilisée.",
        "Esta prueba es incorrecta, ha caducado o ya se usó.",
        "此验证有误、已过期或已被使用。",
    ),
    "Too many wrong answers: try again later.": (
        "Trop de mauvaises réponses : réessaie plus tard.",
        "Demasiadas respuestas incorrectas: inténtalo más tarde.",
        "错误次数过多：请稍后再试。",
    ),
    "No unlock code is set up on this server.": (
        "Aucun code de déverrouillage n'est configuré sur ce serveur.",
        "No hay ningún código de desbloqueo configurado en este servidor.",
        "此服务器未设置解锁码。",
    ),
    "Face ID or Touch ID is not turned on for this device.": (
        "Face ID ou Touch ID n'est pas activé pour cet appareil.",
        "Face ID o Touch ID no está activado en este dispositivo.",
        "此设备未开启面容 ID 或触控 ID。",
    ),
    "Face ID and Touch ID are for a trusted Apple app only.": (
        "Face ID et Touch ID sont réservés à une app Apple de confiance.",
        "Face ID y Touch ID son solo para una app de Apple de confianza.",
        "面容 ID 和触控 ID 仅适用于受信任的 Apple App。",
    ),
    # The hub and the features (§2.5, §2.8).
    "The hub is off on this server (HUB_ENABLED).": (
        "Le hub est désactivé sur ce serveur (HUB_ENABLED).",
        "El hub está desactivado en este servidor (HUB_ENABLED).",
        "此服务器上的 hub 已关闭（HUB_ENABLED）。",
    ),
    "No such feature.": (
        "Cette fonctionnalité n'existe pas.",
        "Esa función no existe.",
        "没有这个功能。",
    ),
    "on must be true or false.": (
        "on doit valoir true ou false.",
        "on debe ser true o false.",
        "on 必须为 true 或 false。",
    ),
    "{} is set {}, not here.": (
        "{} se règle {}, pas ici.",
        "{} se ajusta {}, no aquí.",
        "{}{}设置，而不是在这里。",
    ),
    "on each device": (
        "sur chaque appareil",
        "en cada dispositivo",
        "在每台设备上",
    ),
    "on the server ({})": (
        "sur le serveur ({})",
        "en el servidor ({})",
        "在服务器上（{}）",
    ),
    "{} is turned off on this hub.": (
        "{} est désactivé sur ce hub.",
        "{} está desactivado en este hub.",
        "此 hub 上已关闭 {}。",
    ),
    "This feature has no settings to set here.": (
        "Cette fonctionnalité n'a pas de réglages à faire ici.",
        "Esta función no tiene ajustes que hacer aquí.",
        "此功能没有可在这里设置的项目。",
    ),
    "This feature has no test.": (
        "Cette fonctionnalité n'a pas de test.",
        "Esta función no tiene prueba.",
        "此功能没有测试。",
    ),
    "values must be an object of setting names.": (
        "values doit être un objet de noms de réglages.",
        "values debe ser un objeto de nombres de ajustes.",
        "values 必须是以设置名称为键的对象。",
    ),
    "remove must be a list of setting names.": (
        "remove doit être une liste de noms de réglages.",
        "remove debe ser una lista de nombres de ajustes.",
        "remove 必须是设置名称的列表。",
    ),
    "Too many attempts: wait a little.": (
        "Trop d'essais : attends un peu.",
        "Demasiados intentos: espera un poco.",
        "尝试次数过多：请稍候。",
    ),
    "Nothing starts this server again by itself: restart it on the server.": (
        "Rien ne relance ce serveur tout seul : redémarre-le sur le serveur.",
        "Nada vuelve a arrancar este servidor por sí solo: reinícialo en el servidor.",
        "没有任何机制会自动重新启动此服务器：请在服务器上重启。",
    ),
    # Accounts (§28).
    "The Accounts screen is off on this server (ACCOUNTS_IN_APP).": (
        "L'écran Comptes est désactivé sur ce serveur (ACCOUNTS_IN_APP).",
        "La pantalla Cuentas está desactivada en este servidor (ACCOUNTS_IN_APP).",
        "此服务器上的“账户”页面已关闭（ACCOUNTS_IN_APP）。",
    ),
    "Unknown provider.": ("Fournisseur inconnu.", "Proveedor desconocido.", "未知的服务商。"),
    "{} takes no password here.": (
        "{} ne prend pas de mot de passe ici.",
        "{} no admite contraseña aquí.",
        "{} 在这里不使用密码。",
    ),
    "An address is needed.": (
        "Il faut une adresse.",
        "Hace falta una dirección.",
        "需要填写地址。",
    ),
    "A password is needed.": (
        "Il faut un mot de passe.",
        "Hace falta una contraseña.",
        "需要填写密码。",
    ),
    "A name is needed.": ("Il faut un nom.", "Hace falta un nombre.", "需要填写名称。"),
    "This account is already in the list.": (
        "Ce compte est déjà dans la liste.",
        "Esta cuenta ya está en la lista.",
        "此账户已在列表中。",
    ),
    "{} accounts at most.": (
        "{} comptes au plus.",
        "{} cuentas como máximo.",
        "最多 {} 个账户。",
    ),
    "Addresses start with https://.": (
        "Les adresses commencent par https://.",
        "Las direcciones empiezan por https://.",
        "地址必须以 https:// 开头。",
    ),
    "The SMTP port is 587, 465, 25 or 2525.": (
        "Le port SMTP est 587, 465, 25 ou 2525.",
        "El puerto SMTP es 587, 465, 25 o 2525.",
        "SMTP 端口为 587、465、25 或 2525。",
    ),
    "Tick at least one service.": (
        "Coche au moins un service.",
        "Marca al menos un servicio.",
        "请至少勾选一项服务。",
    ),
    "Tick mail or the calendar.": (
        "Coche les mails ou l'agenda.",
        "Marca el correo o la agenda.",
        "请勾选邮件或日历。",
    ),
    "The sign-in did not say which account.": (
        "La connexion n'a pas dit de quel compte il s'agit.",
        "El inicio de sesión no indicó de qué cuenta se trata.",
        "登录未说明是哪个账户。",
    ),
    "This account has no calendar here.": (
        "Ce compte n'a pas d'agenda ici.",
        "Esta cuenta no tiene agenda aquí.",
        "此账户在这里没有日历。",
    ),
    "This account has no calendar.": (
        "Ce compte n'a pas d'agenda.",
        "Esta cuenta no tiene agenda.",
        "此账户没有日历。",
    ),
    "No such account.": ("Ce compte n'existe pas.", "Esa cuenta no existe.", "没有这个账户。"),
    "No such sign-in.": (
        "Cette connexion n'existe pas.",
        "Ese inicio de sesión no existe.",
        "没有这个登录。",
    ),
    "paused must be true or false.": (
        "paused doit valoir true ou false.",
        "paused debe ser true o false.",
        "paused 必须为 true 或 false。",
    ),
    "services must be an object.": (
        "services doit être un objet.",
        "services debe ser un objeto.",
        "services 必须是对象。",
    ),
    "Unknown service {}.": ("Service inconnu : {}.", "Servicio desconocido: {}.", "未知服务：{}。"),
    "This account offers no {}.": (
        "Ce compte ne propose pas {}.",
        "Esta cuenta no ofrece {}.",
        "此账户不提供 {}。",
    ),
    "{} must be true or false.": (
        "{} doit valoir true ou false.",
        "{} debe ser true o false.",
        "{} 必须为 true 或 false。",
    ),
    "Sign in again and allow {}.": (
        "Reconnecte-toi et autorise {}.",
        "Vuelve a iniciar sesión y permite {}.",
        "请重新登录并允许 {}。",
    ),
    "access is read or write.": (
        "access vaut read ou write.",
        "access es read o write.",
        "access 为 read 或 write。",
    ),
    "Sign in again and allow writing.": (
        "Reconnecte-toi et autorise l'écriture.",
        "Vuelve a iniciar sesión y permite la escritura.",
        "请重新登录并允许写入。",
    ),
    "send must be true or false.": (
        "send doit valoir true ou false.",
        "send debe ser true o false.",
        "send 必须为 true 或 false。",
    ),
    "This server does not send mail.": (
        "Ce serveur n'envoie pas de mails.",
        "Este servidor no envía correos.",
        "此服务器不发送邮件。",
    ),
    "calendars must be a list.": (
        "calendars doit être une liste.",
        "calendars debe ser una lista.",
        "calendars 必须是列表。",
    ),
    "No such calendar in this account.": (
        "Cet agenda n'existe pas dans ce compte.",
        "Esa agenda no existe en esta cuenta.",
        "此账户中没有这个日历。",
    ),
    "This calendar takes no new events here.": (
        "Cet agenda ne prend pas de nouveaux événements ici.",
        "Esta agenda no admite eventos nuevos aquí.",
        "此日历在这里不能添加新日程。",
    ),
    "Mail from this provider takes an app password here.": (
        "Les mails de ce fournisseur prennent un mot de passe d'application ici.",
        "El correo de este proveedor usa una contraseña de aplicación aquí.",
        "此服务商的邮件在这里需要应用专用密码。",
    ),
    "No Google sign-in on this server.": (
        "Pas de connexion Google sur ce serveur.",
        "No hay inicio de sesión de Google en este servidor.",
        "此服务器不支持 Google 登录。",
    ),
    "No Google sign-in for the web app here.": (
        "Pas de connexion Google pour l'app web ici.",
        "No hay inicio de sesión de Google para la app web aquí.",
        "这里的网页版不支持 Google 登录。",
    ),
    "No Microsoft sign-in on this server.": (
        "Pas de connexion Microsoft sur ce serveur.",
        "No hay inicio de sesión de Microsoft en este servidor.",
        "此服务器不支持 Microsoft 登录。",
    ),
    "code, code_verifier and redirect_uri are needed.": (
        "Il faut code, code_verifier et redirect_uri.",
        "Hacen falta code, code_verifier y redirect_uri.",
        "需要 code、code_verifier 和 redirect_uri。",
    ),
    "Google did not answer.": (
        "Google n'a pas répondu.",
        "Google no respondió.",
        "Google 没有响应。",
    ),
    "Microsoft did not answer.": (
        "Microsoft n'a pas répondu.",
        "Microsoft no respondió.",
        "Microsoft 没有响应。",
    ),
    "The calendar server refused the login.": (
        "Le serveur d'agenda a refusé la connexion.",
        "El servidor de agenda rechazó el acceso.",
        "日历服务器拒绝了登录。",
    ),
    "The contacts server did not answer.": (
        "Le serveur de contacts n'a pas répondu.",
        "El servidor de contactos no respondió.",
        "联系人服务器没有响应。",
    ),
    "The contacts server refused the login.": (
        "Le serveur de contacts a refusé la connexion.",
        "El servidor de contactos rechazó el acceso.",
        "联系人服务器拒绝了登录。",
    ),
    "The mail server did not answer.": (
        "Le serveur de mails n'a pas répondu.",
        "El servidor de correo no respondió.",
        "邮件服务器没有响应。",
    ),
    "The mail server refused the login.": (
        "Le serveur de mails a refusé la connexion.",
        "El servidor de correo rechazó el acceso.",
        "邮件服务器拒绝了登录。",
    ),
    # Followed repositories (§29).
    "The followed repositories are not on this server.": (
        "Les dépôts suivis ne sont pas sur ce serveur.",
        "Los repositorios seguidos no están en este servidor.",
        "此服务器上没有关注的仓库。",
    ),
    "No such repository.": (
        "Ce dépôt n'existe pas.",
        "Ese repositorio no existe.",
        "没有这个仓库。",
    ),
    "token is required.": ("Il faut un jeton.", "Hace falta un token.", "需要令牌。"),
    "That does not look like a token.": (
        "Ça ne ressemble pas à un jeton.",
        "Eso no parece un token.",
        "这看起来不像令牌。",
    ),
    "follow's values must be true or false.": (
        "Les valeurs de follow doivent valoir true ou false.",
        "Los valores de follow deben ser true o false.",
        "follow 的值必须为 true 或 false。",
    ),
    "follow is an object of true/false or a list of names.": (
        "follow est un objet de true/false ou une liste de noms.",
        "follow es un objeto de true/false o una lista de nombres.",
        "follow 是 true/false 对象或名称列表。",
    ),
    "Unknown: {}.": ("Inconnu : {}.", "Desconocido: {}.", "未知：{}。"),
    "provider is one of {}.": (
        "provider vaut l'un de {}.",
        "provider es uno de {}.",
        "provider 必须是 {} 之一。",
    ),
    "auth is one of {}.": ("auth vaut l'un de {}.", "auth es uno de {}.", "auth 必须是 {} 之一。"),
    "Only GitHub uses the server's own token.": (
        "Seul GitHub utilise le jeton du serveur.",
        "Solo GitHub usa el token del propio servidor.",
        "只有 GitHub 使用服务器自己的令牌。",
    ),
    "The server has no GITHUB_TOKEN.": (
        "Le serveur n'a pas de GITHUB_TOKEN.",
        "El servidor no tiene GITHUB_TOKEN.",
        "服务器没有 GITHUB_TOKEN。",
    ),
    "{} is not followed through your computers.": (
        "{} n'est pas suivi par tes ordinateurs.",
        "{} no se sigue a través de tus ordenadores.",
        "{} 不通过你的电脑关注。",
    ),
    "{} has no device sign-in: use a token.": (
        "{} n'a pas de connexion par code : utilise un jeton.",
        "{} no tiene inicio de sesión por código: usa un token.",
        "{} 不支持设备代码登录：请使用令牌。",
    ),
    "{} did not accept this token.": (
        "{} n'a pas accepté ce jeton.",
        "{} no aceptó este token.",
        "{} 不接受此令牌。",
    ),
    "{} did not accept the token.": (
        "{} n'a pas accepté le jeton.",
        "{} no aceptó el token.",
        "{} 不接受该令牌。",
    ),
    "This account is already added.": (
        "Ce compte est déjà ajouté.",
        "Esta cuenta ya está añadida.",
        "此账户已添加。",
    ),
    "{} accounts at most": ("{} comptes au plus", "{} cuentas como máximo", "最多 {} 个账户"),
    "{} repositories at most": (
        "{} dépôts au plus",
        "{} repositorios como máximo",
        "最多 {} 个仓库",
    ),
    "This provider has no device sign-in.": (
        "Ce fournisseur n'a pas de connexion par code.",
        "Este proveedor no tiene inicio de sesión por código.",
        "此服务商不支持设备代码登录。",
    ),
    "This account does not sign in with a token.": (
        "Ce compte ne se connecte pas avec un jeton.",
        "Esta cuenta no inicia sesión con un token.",
        "此账户不使用令牌登录。",
    ),
    "The host did not accept this token.": (
        "L'hôte n'a pas accepté ce jeton.",
        "El host no aceptó este token.",
        "该主机不接受此令牌。",
    ),
    "Sign in to this account first.": (
        "Connecte d'abord ce compte.",
        "Inicia sesión en esta cuenta primero.",
        "请先登录此账户。",
    ),
    "This account is followed through your computers: type the repository instead.": (
        "Ce compte est suivi par tes ordinateurs : tape plutôt le dépôt.",
        "Esta cuenta se sigue a través de tus ordenadores: escribe el repositorio.",
        "此账户通过你的电脑关注：请直接输入仓库。",
    ),
    "path is the repository's path, as owner/name.": (
        "path est le chemin du dépôt, sous la forme propriétaire/nom.",
        "path es la ruta del repositorio, como propietario/nombre.",
        "path 是仓库路径，格式为 所有者/名称。",
    ),
    "path is org/project/repository, in this account's org.": (
        "path est org/projet/dépôt, dans l'organisation de ce compte.",
        "path es org/proyecto/repositorio, en la organización de esta cuenta.",
        "path 为 组织/项目/仓库，且属于此账户的组织。",
    ),
    "path looks like a key or token.": (
        "path ressemble à une clé ou un jeton.",
        "path parece una clave o un token.",
        "path 看起来像密钥或令牌。",
    ),
    "account is the id of one of GET /dev/accounts.": (
        "account est l'identifiant d'un des comptes de GET /dev/accounts.",
        "account es el id de una de las cuentas de GET /dev/accounts.",
        "account 是 GET /dev/accounts 中某个账户的 id。",
    ),
    "No OAuth application is set for {}: use a token instead.": (
        "Aucune application OAuth n'est réglée pour {} : utilise plutôt un jeton.",
        "No hay ninguna aplicación OAuth configurada para {}: usa un token.",
        "{} 未设置 OAuth 应用：请改用令牌。",
    ),
    "{} is not in DEV_LOCAL_HOSTS: add it to the server's settings first.": (
        "{} n'est pas dans DEV_LOCAL_HOSTS : ajoute-le d'abord aux réglages du serveur.",
        "{} no está en DEV_LOCAL_HOSTS: añádelo primero a los ajustes del servidor.",
        "{} 不在 DEV_LOCAL_HOSTS 中：请先将其加入服务器设置。",
    ),
    "The sign-in could not start: {}": (
        "La connexion n'a pas pu démarrer : {}",
        "No se pudo iniciar sesión: {}",
        "无法开始登录：{}",
    ),
    "The sign-in could not be checked: {}": (
        "La connexion n'a pas pu être vérifiée : {}",
        "No se pudo comprobar el inicio de sesión: {}",
        "无法验证登录：{}",
    ),
    "The new token could not be checked: {}": (
        "Le nouveau jeton n'a pas pu être vérifié : {}",
        "No se pudo comprobar el nuevo token: {}",
        "无法验证新令牌：{}",
    ),
    "The host could not be asked: {}": (
        "L'hôte n'a pas pu être interrogé : {}",
        "No se pudo consultar al host: {}",
        "无法查询该主机：{}",
    ),
    "The repositories could not be listed: {}": (
        "Les dépôts n'ont pas pu être listés : {}",
        "No se pudieron listar los repositorios: {}",
        "无法列出仓库：{}",
    ),
    "{} could not be asked: {}": (
        "{} n'a pas pu être interrogé : {}",
        "No se pudo consultar a {}: {}",
        "无法查询 {}：{}",
    ),
    "host must be reached over https": (
        "l'hôte doit être joint en https",
        "al host se debe llegar por https",
        "必须通过 https 访问该主机",
    ),
    "host must be a domain name, not an address": (
        "l'hôte doit être un nom de domaine, pas une adresse",
        "el host debe ser un nombre de dominio, no una dirección",
        "主机必须是域名，而不是地址",
    ),
    "host must be a domain name, reached over https": (
        "l'hôte doit être un nom de domaine, joint en https",
        "el host debe ser un nombre de dominio, accesible por https",
        "主机必须是通过 https 访问的域名",
    ),
    "port must be a number from 1 to 65535": (
        "le port doit être un nombre de 1 à 65535",
        "el puerto debe ser un número de 1 a 65535",
        "端口必须是 1 到 65535 之间的数字",
    ),
    "org must be the organization's name as in dev.azure.com/<org>": (
        "org doit être le nom de l'organisation, comme dans dev.azure.com/<org>",
        "org debe ser el nombre de la organización, como en dev.azure.com/<org>",
        "org 必须是组织名称，与 dev.azure.com/<org> 中一致",
    ),
    "unknown provider {}": (
        "fournisseur inconnu : {}",
        "proveedor desconocido: {}",
        "未知服务商：{}",
    ),
    "{} is an address, not a name": (
        "{} est une adresse, pas un nom",
        "{} es una dirección, no un nombre",
        "{} 是地址，而不是名称",
    ),
    "{} could not be resolved": (
        "{} est introuvable",
        "No se encuentra {}",
        "无法解析 {}",
    ),
    "{} could not be reached": (
        "{} est injoignable",
        "No se puede contactar con {}",
        "无法连接 {}",
    ),
    "{} resolves to {}: the server never calls it": (
        "{} mène à {} : le serveur ne l'appelle jamais",
        "{} lleva a {}: el servidor nunca la llama",
        "{} 解析为{}：服务器从不调用它",
    ),
    "a loopback, link-local, multicast or unspecified address": (
        "une adresse de bouclage, lien-local, multicast ou non spécifiée",
        "una dirección de bucle local, de enlace local, multidifusión o sin especificar",
        "回环、链路本地、多播或未指定地址",
    ),
    "a reserved address": ("une adresse réservée", "una dirección reservada", "保留地址"),
    # The Models screen (§36).
    "{} is {}: the server never calls it": (
        "{} est {} : le serveur ne l'appelle jamais",
        "{} es {}: el servidor nunca la llama",
        "{} 是{}：服务器从不调用它",
    ),
    "{} is the server itself: type the model server's container name, such as "
    "http://ollama:11434, or host.docker.internal for a model on the server's host.": (
        "{} est le serveur lui-même : indique le nom du conteneur du serveur de modèles, "
        "comme http://ollama:11434, ou host.docker.internal pour un modèle sur la machine du "
        "serveur.",
        "{} es el propio servidor: escribe el nombre del contenedor del servidor de modelos, "
        "como http://ollama:11434, o host.docker.internal para un modelo en la máquina del "
        "servidor.",
        "{} 就是服务器本身：请填写模型服务器的容器名，例如 http://ollama:11434；"
        "若模型在服务器所在的主机上，请填写 host.docker.internal。",
    ),
    "base_url is an http(s) address such as http://192.168.1.50:11434/v1.": (
        "L'adresse est en http(s), comme http://192.168.1.50:11434/v1.",
        "La dirección es http(s), como http://192.168.1.50:11434/v1.",
        "地址须为 http(s)，例如 http://192.168.1.50:11434/v1。",
    ),
    "The server's model answers now: pick another model first.": (
        "Le modèle du serveur répond en ce moment : choisis d'abord un autre modèle.",
        "El modelo del servidor responde ahora: elige antes otro modelo.",
        "服务器的模型正在回答：请先选择另一个模型。",
    ),
    "The server's model is turned off: turn it on first.": (
        "Le modèle du serveur est désactivé : active-le d'abord.",
        "El modelo del servidor está desactivado: actívalo antes.",
        "服务器的模型已关闭：请先将其开启。",
    ),
    "a private address": ("une adresse privée", "una dirección privada", "私有地址"),
    "Port {} of {} is not one the server calls.": (
        "Le port {} de {} n'est pas un de ceux que le serveur appelle.",
        "El puerto {} de {} no es uno de los que llama el servidor.",
        "端口 {}（{}）不是服务器会调用的端口。",
    ),
    "The address is not one the server calls: https only.": (
        "Le serveur n'appelle pas cette adresse : https seulement.",
        "El servidor no llama a esta dirección: solo https.",
        "服务器不会调用此地址：仅限 https。",
    ),
    "The address is not one the server calls.": (
        "Le serveur n'appelle pas cette adresse.",
        "El servidor no llama a esta dirección.",
        "服务器不会调用此地址。",
    ),
    "The port is one of {}.": (
        "Le port est l'un de ceux-ci : {}.",
        "El puerto es uno de estos: {}.",
        "端口必须是以下之一：{}。",
    ),
    "{} resolves to a private address. If it is your own server on your local network, add "
    "{} to DEV_LOCAL_HOSTS in the server's settings and tick 'On my local network' for this "
    "account.": (
        "{} mène à une adresse privée. Si c'est ton propre serveur sur ton réseau local, "
        "ajoute {} à DEV_LOCAL_HOSTS dans les réglages du serveur et coche « Sur mon réseau "
        "local » pour ce compte.",
        "{} lleva a una dirección privada. Si es tu propio servidor en tu red local, añade "
        "{} a DEV_LOCAL_HOSTS en los ajustes del servidor y marca «En mi red local» para esta "
        "cuenta.",
        "{} 解析为私有地址。如果这是你本地网络中的服务器，请在服务器设置的 DEV_LOCAL_HOSTS 中加入 "
        "{}，并为此账户勾选“在我的本地网络”。",
    ),
    "Port {} is not one the server calls: 443 and 8443, or add {}:{} to DEV_LOCAL_HOSTS in "
    "the server's settings.": (
        "Le serveur n'appelle pas le port {} : 443 et 8443, ou ajoute {}:{} à DEV_LOCAL_HOSTS "
        "dans les réglages du serveur.",
        "El servidor no llama al puerto {}: 443 y 8443, o añade {}:{} a DEV_LOCAL_HOSTS en "
        "los ajustes del servidor.",
        "服务器不调用端口 {}：只调用 443 和 8443，或在服务器设置的 DEV_LOCAL_HOSTS 中加入 {}:{}。",
    ),
    # Linear and Jira (§37).
    "The issue trackers are not on this server.": (
        "Les gestionnaires de tickets ne sont pas sur ce serveur.",
        "Los gestores de incidencias no están en este servidor.",
        "此服务器上没有问题跟踪器。",
    ),
    "No such issue.": ("Ce ticket n'existe pas.", "Esa incidencia no existe.", "没有这个问题。"),
    "Add a token to this account first.": (
        "Ajoute d'abord un jeton à ce compte.",
        "Añade primero un token a esta cuenta.",
        "请先为此账户添加令牌。",
    ),
    "email is required: the one of your Atlassian account.": (
        "L'e-mail est requis : celui de ton compte Atlassian.",
        "Hace falta el correo: el de tu cuenta de Atlassian.",
        "需要邮箱：你的 Atlassian 账户的邮箱。",
    ),
    "That does not look like an email address.": (
        "Cela ne ressemble pas à une adresse e-mail.",
        "Eso no parece una dirección de correo.",
        "这看起来不像邮箱地址。",
    ),
    "site is required: your-company.atlassian.net.": (
        "Le site est requis : ton-entreprise.atlassian.net.",
        "Hace falta el sitio: tu-empresa.atlassian.net.",
        "需要站点：your-company.atlassian.net。",
    ),
    "site is a Jira Cloud address: your-company.atlassian.net.": (
        "Le site est une adresse Jira Cloud : ton-entreprise.atlassian.net.",
        "El sitio es una dirección de Jira Cloud: tu-empresa.atlassian.net.",
        "站点应为 Jira Cloud 地址：your-company.atlassian.net。",
    ),
    "The tracker did not accept this token.": (
        "Le gestionnaire n'a pas accepté ce jeton.",
        "El gestor no aceptó este token.",
        "跟踪器不接受此令牌。",
    ),
    "The tracker could not be asked: {}": (
        "Le gestionnaire n'a pas pu être interrogé : {}",
        "No se pudo consultar el gestor: {}",
        "无法访问跟踪器：{}",
    ),
    "At most {} tracker accounts.": (
        "{} comptes de gestionnaire au plus.",
        "{} cuentas de gestor como máximo.",
        "最多 {} 个跟踪器账户。",
    ),
    "scopes is a list of ids.": (
        "scopes est une liste d'identifiants.",
        "scopes es una lista de ids.",
        "scopes 是 id 列表。",
    ),
    "At most {} at once.": (
        "{} au plus à la fois.",
        "{} como máximo a la vez.",
        "一次最多 {} 个。",
    ),
    "Not reached by this account: {}.": (
        "Non accessible avec ce compte : {}.",
        "Esta cuenta no lo alcanza: {}.",
        "此账户无法访问：{}。",
    ),
    "state is the id of a status the issue may move to.": (
        "state est l'identifiant d'un statut vers lequel le ticket peut passer.",
        "state es el id de un estado al que la incidencia puede pasar.",
        "state 是问题可转入的状态的 id。",
    ),
    "The issue cannot move to that status.": (
        "Le ticket ne peut pas passer à ce statut.",
        "La incidencia no puede pasar a ese estado.",
        "该问题无法转入此状态。",
    ),
    "This account may not change issues: allow actions for it first.": (
        "Ce compte ne peut pas modifier les tickets : autorise d'abord les actions.",
        "Esta cuenta no puede cambiar incidencias: permite primero las acciones.",
        "此账户不能修改问题：请先允许其执行操作。",
    ),
    "This issue has no number a session can name.": (
        "Ce ticket n'a pas de numéro qu'une session puisse nommer.",
        "Esta incidencia no tiene un número que una sesión pueda nombrar.",
        "此问题没有会话可以引用的编号。",
    ),
    # The notes from the coding sessions (§14.8).
    "The notes from the coding sessions cannot be written now.": (
        "Les fiches de tes sessions de code ne peuvent pas être écrites pour l'instant.",
        "Las notas de tus sesiones de código no se pueden escribir ahora.",
        "现在无法根据编程会话编写笔记。",
    ),
    "The coding sessions are being read already.": (
        "Les sessions de code sont déjà en train d'être lues.",
        "Las sesiones de código ya se están leyendo.",
        "正在读取编程会话。",
    ),
    # GitHub Projects (§38).
    "The GitHub token cannot use Projects: it needs the `read:project` scope to look at a "
    "board and `project` to move cards. Add it to the token (github.com/settings/tokens), "
    "or sign in again from Settings with a token that has it.": (
        "Le jeton GitHub ne peut pas utiliser les Projects : il lui faut le scope "
        "`read:project` pour voir un tableau et `project` pour déplacer des cartes. Ajoute-le "
        "au jeton (github.com/settings/tokens), ou reconnecte-toi depuis les Réglages avec un "
        "jeton qui l'a.",
        "El token de GitHub no puede usar Projects: necesita el scope `read:project` para ver "
        "un tablero y `project` para mover tarjetas. Añádelo al token "
        "(github.com/settings/tokens), o vuelve a iniciar sesión desde Ajustes con un token "
        "que lo tenga.",
        "GitHub 令牌无法使用 Projects：查看看板需要 `read:project` 权限，移动卡片需要 "
        "`project` 权限。请在令牌中添加（github.com/settings/tokens），或在设置中用带有该权限的"
        "令牌重新登录。",
    ),
    "GitHub did not accept the token.": (
        "GitHub n'a pas accepté le jeton.",
        "GitHub no aceptó el token.",
        "GitHub 不接受此令牌。",
    ),
    "No such project.": ("Ce projet n'existe pas.", "Ese proyecto no existe.", "没有这个项目。"),
    "No such card.": ("Cette carte n'existe pas.", "Esa tarjeta no existe.", "没有这张卡片。"),
    "That is not an option of the field.": (
        "Ce n'est pas une option du champ.",
        "Esa no es una opción del campo.",
        "这不是该字段的选项。",
    ),
    "This project has no such single-select field to move cards by.": (
        "Ce projet n'a pas de champ à choix unique pour déplacer les cartes.",
        "Este proyecto no tiene un campo de selección única para mover tarjetas.",
        "此项目没有可用于移动卡片的单选字段。",
    ),
    "The card changed on GitHub since the app showed it: nothing was moved. Look again.": (
        "La carte a changé sur GitHub depuis son affichage : rien n'a été déplacé. Regarde à "
        "nouveau.",
        "La tarjeta cambió en GitHub desde que la app la mostró: no se movió nada. Vuelve a mirar.",
        "自应用显示后，该卡片已在 GitHub 上变化：没有移动任何内容。请重新查看。",
    ),
}


@cache
def _patterns() -> list[tuple[re.Pattern[str], str]]:
    """Templates with values, most specific first: the one with the most fixed words wins."""
    found = []
    for english in MESSAGES:
        if "{}" not in english:
            continue
        parts = [re.escape(part) for part in english.split("{}")]
        found.append((re.compile("(.+?)".join(parts) + r"\Z", re.DOTALL), english))
    found.sort(key=lambda pair: -len(pair[1].replace("{}", "")))
    return found


def localize(detail: str, language: str) -> str:
    """``detail`` in ``language`` when the catalogue knows it, else as it is."""
    if language not in LANGUAGES or not detail:
        return detail
    index = LANGUAGES.index(language)
    if (known := MESSAGES.get(detail)) is not None:
        return known[index]
    for pattern, english in _patterns():
        if (match := pattern.match(detail)) is not None:
            values = [localize(value, language) for value in match.groups()]
            return MESSAGES[english][index].format(*values)
    return detail
