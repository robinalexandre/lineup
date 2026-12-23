---
source: docs/support.md
source-sha256: bbe9d42c9636e8bf76c863c0f779386a2e71731978745cac22788885b748a40b
---

# Assistance de Lineup

Lineup est l'app iPhone et Mac d'un assistant personnel que vous hébergez vous-même, sur
votre propre serveur : votre hub. L'app vous montre ce qui vous attend et vous laisse agir.
Les deux sont open source, maintenus sur
[github.com/robinalexandre/lineup](https://github.com/robinalexandre/lineup).

## Pour commencer

1. Installez votre hub : [install.md](install.md) le met sur un serveur en quelques étapes,
   puis [hub.md](hub.md) active ce dont l'app a besoin.
2. Ouvrez Lineup et touchez **J'ai déjà un serveur**. Le même écran explique comment avoir un
   serveur si vous n'en avez pas : le guide pas à pas du site, le même avec des mots simples, ou
   la commande d'installation.
3. Tapez l'adresse de votre hub : Lineup vérifie qu'un hub y répond.
4. Tapez le code d'appairage que votre hub vous donne, scannez son QR code, ou ouvrez le lien
   d'appairage qu'il vous a envoyé.
5. Confirmez l'adresse du serveur, puis choisissez les notifications à autoriser.

Juste envie de regarder ? Touchez **Essayer la démo** sur le premier écran pour découvrir l'app
sur des données d'exemple. Rien n'est envoyé. Quittez la démo depuis Réglages › À propos ›
**Quitter la démo**, ou depuis le bandeau en haut des listes.

## Questions fréquentes

**L'app dit que cet appareil n'est plus appairé.** Votre hub l'a révoqué, ou son jeton a
expiré. Demandez un nouveau code d'appairage à votre hub et appairez de nouveau.

**Un écran dit qu'une fonctionnalité est coupée sur mon hub.** Rallumez-la dans Réglages ›
Fonctionnalités, ou sur le hub. Ses données ont été gardées.

**Je ne reçois pas de notifications.** Vérifiez que les notifications sont autorisées pour
Lineup dans les réglages de votre appareil et dans Réglages › Notifications de Lineup. La
façon dont les notifications arrivent à l'app de l'App Store est expliquée dans la politique
de confidentialité ([privacy.md](privacy.md#notifications)) ; une copie que vous construisez
et signez vous-même les reçoit directement de votre hub
([hub.md](hub.md#notifications-push)).

**L'app marche-t-elle hors ligne ?** Oui. Elle montre la dernière copie reçue, et envoie ce
que vous avez changé dès que la connexion revient.

**Mon hub tourne chez moi, sans HTTPS.** Lineup joint un hub à une adresse du réseau de la
maison en HTTP simple, une fois l'accès au réseau local autorisé, et signale la connexion
comme non chiffrée ; partout ailleurs il lui faut HTTPS
([install.md](install.md#un-serveur-à-la-maison)).

**Que voit l'éditeur de mes données ?** Rien. Voir la
[politique de confidentialité](privacy.md).

**Quelles langues ?** Français, anglais, espagnol et chinois simplifié.

## Contact

- **Une question, un bug, une idée** : ouvrez une issue sur
  [github.com/robinalexandre/lineup/issues](https://github.com/robinalexandre/lineup/issues).
  Indiquez l'appareil, la version de son système et celle de Lineup : Réglages › À propos ›
  **Copier le diagnostic** les donne toutes, sans jeton ni contenu.
- **Un problème de sécurité, ou ce que vous préférez ne pas écrire en public** : le
  formulaire privé de [SECURITY.md](../../SECURITY.md). Seul le mainteneur le lit.

Lineup est maintenu par une personne sur son temps libre : les réponses arrivent en général
en quelques jours.
