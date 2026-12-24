/**
 * A screen of a feature turned off on the hub (docs/hub-api.md §2.5): a deep link or an old
 * bookmark to it lands on a short page saying so, with a button to turn it on again when
 * the app may, instead of a screen that fails on every call.
 */

import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useId, useState, type ReactNode } from 'react';
import { Link } from 'react-router';
import type { Feature } from '../../api/about';
import { featuresQuery, hubFeatureName, switchFeature } from '../../api/features';
import { hub } from '../../api/hub';
import { paths } from '../../app/links';
import { refreshAbout } from '../../shared/AboutProvider';
import { offers } from '../../shared/assistant';
import { useToast } from '../../shared/toast';
import { featureErrorText } from './FeaturesScreen';
import { featureOffCopy as copy, featuresCopy } from './copy';
import { PendingButton } from '../../design/PendingButton';

export function Offered({ feature, children }: { feature: Feature; children: ReactNode }) {
  if (offers(feature)) return children;
  return <FeatureOff feature={feature} />;
}

function FeatureOff({ feature }: { feature: Feature }) {
  const titleId = useId();
  const queryClient = useQueryClient();
  const toast = useToast();
  const list = useQuery({ ...featuresQuery(hub), retry: false });
  const state = list.data?.features.find((entry) => entry.name === hubFeatureName(feature));
  const [working, setWorking] = useState(false);

  const turnOn = async () => {
    if (!state) return;
    setWorking(true);
    try {
      const after = await switchFeature(hub, state.name, true);
      queryClient.setQueryData(featuresQuery(hub).queryKey, (old) =>
        old ? { features: old.features.map((entry) => (entry.name === after.name ? after : entry)) } : old,
      );
      if (after.restart_needed && !after.served) toast.show({ text: featuresCopy.restartOn });
      await refreshAbout(queryClient);
    } catch (error) {
      toast.show({ text: featureErrorText(error) });
    } finally {
      setWorking(false);
    }
  };

  return (
    <section className="placeholder feature-off" aria-labelledby={titleId}>
      <h1 className="t-title2" id={titleId}>
        {state ? copy.title(state.label) : copy.titleUnknown}
      </h1>
      <p className="t-secondary">
        {state?.switchable ? copy.switchable : (state?.missing ?? featuresCopy.serverFallback)}
      </p>
      {state?.switchable ? (
        <PendingButton className="button--primary" onClick={() => void turnOn()} pending={working}>
          {working ? copy.turningOn : copy.turnOn}
        </PendingButton>
      ) : null}
      <Link className="button button--plain" to={paths.features()}>
        {copy.allFeatures}
      </Link>
    </section>
  );
}
