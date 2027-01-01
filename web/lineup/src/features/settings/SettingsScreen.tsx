/**
 * Réglages (DESIGN §9.3): what Lineup does, what it is connected to, the assistant's screens,
 * the main chats and alerts, then this device with its language and, last, "Déconnecter".
 */

import { useId, useState, type ReactNode } from 'react';
import { Link, useNavigate } from 'react-router';
import { paths } from '../../app/links';
import { useSession } from '../../auth/session';
import { Icon } from '../../design/Icon';
import { PendingButton } from '../../design/PendingButton';
import { offers } from '../../shared/assistant';
import { useNarrow } from '../../shared/hooks';
import { LANGUAGES, LANGUAGE_NAMES, browserLanguage, hubLanguage, languageChoice, supported, useLanguage } from '../../shared/i18n';
import { accountsCopy } from '../accounts/copy';
import { bankingCopy } from '../banking/copy';
import { modelsCopy } from '../models/copy';
import { PasskeysSection } from '../passkeys/PasskeysSection';
import { FollowedReposSettingsLink } from '../repos/entry';
import { TrackersSettingsLink } from '../trackers/entry';
import { GithubProjectsSettingsLink } from '../githubProjects/entry';
import { ToolsSettingsLink } from '../tools/entry';
import { remoteCopy } from '../sessions/remote/copy';
import { devicesCopy } from './devices/copy';
import { remoteOffered } from '../sessions/remote/queries';
import { usageCopy } from '../usage/copy';
import { shellCopy } from '../../shell/copy';
import { settingsCopy as copy } from './copy';
import { ConfidentialSection } from './ConfidentialSection';
import { MainChannelsSection } from './MainChannelsSection';
import { NeedsYouSection } from './NeedsYouSection';
import { paymentsCopy } from './paymentsCopy';
import { SessionAlertsSection } from './SessionAlertsSection';
import { UpdatesSection } from './UpdatesSection';
import './settings.css';

export function SettingsScreen() {
  const { device, signOut } = useSession();
  const navigate = useNavigate();
  const [working, setWorking] = useState(false);
  const narrow = useNarrow();

  const links = [
    { feature: 'followups' as const, to: paths.followUps(), title: copy.assistant.followUps, footer: copy.assistant.followUpsFooter },
    { feature: 'sentinel' as const, to: paths.sentinel(), title: copy.assistant.sentinel, footer: copy.assistant.sentinelFooter },
    { feature: 'autonomy' as const, to: paths.approvals(), title: copy.assistant.approvals, footer: copy.assistant.approvalsFooter },
    { feature: 'mail_send' as const, to: paths.mailSend(), title: copy.assistant.mailSend, footer: copy.assistant.mailSendFooter },
    { feature: 'payments' as const, to: paths.payments(), title: paymentsCopy.title, footer: paymentsCopy.footer },
  ].filter((link) => offers(link.feature));

  const onSignOut = async () => {
    if (!window.confirm(copy.signOutConfirm)) return;
    setWorking(true);
    await signOut();
    navigate(paths.pair(), { replace: true });
  };

  return (
    <section className="settings" aria-labelledby="settings-title">
      <h1 className={narrow ? 'visually-hidden' : 't-large-title screen-title'} id="settings-title">
        {copy.title}
      </h1>
      <LinkGroup title={shellCopy.place.help} hideTitle>
        <SettingsLink to={paths.help()} title={shellCopy.place.help} footer={shellCopy.about.help} />
      </LinkGroup>
      <LinkGroup title={copy.groupFeatures}>
        <SettingsLink to={paths.features()} title={copy.features.title} footer={copy.features.linkFooter} />
        <FollowedReposSettingsLink />
        <TrackersSettingsLink />
        <GithubProjectsSettingsLink />
        {remoteOffered() ? (
          <SettingsLink to={paths.sessionsSettings()} title={remoteCopy.settings.title} footer={remoteCopy.settings.linkFooter} />
        ) : null}
      </LinkGroup>
      <LinkGroup title={copy.groupConnected}>
        <SettingsLink to={paths.devices()} title={devicesCopy.title} footer={devicesCopy.linkFooter} />
        {offers('accounts') ? <SettingsLink to={paths.accounts()} title={accountsCopy.title} footer={accountsCopy.linkFooter} /> : null}
        {offers('banking') ? <SettingsLink to={paths.banking()} title={bankingCopy.title} footer={bankingCopy.linkFooter} /> : null}
        {offers('models') ? <SettingsLink to={paths.models()} title={modelsCopy.title} footer={modelsCopy.linkFooter} /> : null}
        <ToolsSettingsLink />
      </LinkGroup>
      {links.length > 0 ? (
        <LinkGroup title={copy.assistant.title}>
          {links.map((link) => (
            <SettingsLink key={link.to} to={link.to} title={link.title} footer={link.footer} />
          ))}
        </LinkGroup>
      ) : null}
      <MainChannelsSection />
      <NeedsYouSection />
      <SessionAlertsSection />
      <ConfidentialSection />
      <UpdatesSection />
      {offers('usage_analytics') ? (
        <LinkGroup title={usageCopy.title}>
          <SettingsLink to={paths.usage()} title={usageCopy.title} footer={usageCopy.linkFooter} />
        </LinkGroup>
      ) : null}
      <PasskeysSection />
      <div className="settings__group">
        <h2 className="t-section-header">{copy.thisDevice}</h2>
        <div className="settings__card">
          <p className="t-headline">{device?.name}</p>
          <p className="t-subheadline">{device?.machine ? copy.machine(device.machine) : copy.noMachine}</p>
          <p className="t-subheadline">{copy.version(__APP_VERSION__)}</p>
        </div>
        <LanguagePicker />
        <PendingButton className="settings__sign-out" onClick={onSignOut} pending={working}>
          <Icon name="signOut" size={15} />
          {working ? copy.signingOut : copy.signOut}
        </PendingButton>
        <p className="t-subheadline">{copy.signOutFooter}</p>
      </div>
    </section>
  );
}

function LinkGroup({ title, hideTitle = false, children }: { title: string; hideTitle?: boolean; children: ReactNode }) {
  return (
    <div className="settings__group">
      {hideTitle ? null : <h2 className="t-section-header">{title}</h2>}
      <nav className="settings__links" aria-label={title}>
        {children}
      </nav>
    </div>
  );
}

function SettingsLink({ to, title, footer }: { to: string; title: string; footer: string }) {
  return (
    <Link to={to} className="settings__link">
      <span className="t-headline">{title}</span>
      <span className="t-subheadline t-secondary">{footer}</span>
      <Icon name="chevronRight" size={14} />
    </Link>
  );
}

/** The app's language on this device; none chosen follows the hub's, else the browser's. */
function LanguagePicker() {
  const id = useId();
  const footerId = useId();
  useLanguage();
  const choice = languageChoice.use();
  const hub = hubLanguage();
  const follow = hub ? copy.languageHub(LANGUAGE_NAMES[hub]) : copy.languageBrowser(LANGUAGE_NAMES[browserLanguage()]);
  return (
    <>
      <div className="settings__card settings__language">
        <label className="t-headline" htmlFor={id}>
          {copy.language}
        </label>
        <select
          id={id}
          className="assistant__select"
          value={choice ?? ''}
          aria-describedby={footerId}
          onChange={(event) => languageChoice.set(supported(event.target.value))}
        >
          <option value="">{follow}</option>
          {LANGUAGES.map((language) => (
            <option key={language} value={language} lang={language}>
              {LANGUAGE_NAMES[language]}
            </option>
          ))}
        </select>
      </div>
      <p className="t-subheadline" id={footerId}>
        {copy.languageFooter}
      </p>
    </>
  );
}
