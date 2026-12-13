/**
 * The model that answers, picked by the chat's composer (docs/hub-api.md §36): shown only
 * when the hub offers `models` and two at least can be picked (the server's own drops out once
 * turned off); a hub without the route (an older one)
 * answers `404` and nothing shows. The change applies from the next message on.
 */

import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useId, useState } from 'react';
import { hub } from '../../api/hub';
import { modelsQuery, offered as choices, pickModel } from '../../api/models';
import { offers } from '../../shared/assistant';
import { useToast } from '../../shared/toast';
import { modelsCopy as copy } from './copy';
import { modelsErrorText } from './errors';
import './models.css';

export function ModelSwitch() {
  const offered = offers('models');
  const id = useId();
  const queryClient = useQueryClient();
  const toast = useToast();
  const list = useQuery({ ...modelsQuery(hub), enabled: offered, retry: false });
  const [busy, setBusy] = useState(false);

  const models = list.data ? choices(list.data) : [];
  if (!offered || !list.data || models.length < 2) return null;

  const pick = async (modelId: string) => {
    const model = models.find((entry) => entry.id === modelId);
    if (!model || model.active) return;
    setBusy(true);
    try {
      queryClient.setQueryData(modelsQuery(hub).queryKey, await pickModel(hub, modelId));
      toast.show({ text: copy.picked(model.label) });
    } catch (error) {
      toast.show({ text: `${copy.switcher.failed} ${modelsErrorText(error)}` });
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="model-switch">
      <label htmlFor={id} className="t-caption t-secondary">
        {copy.switcher.label}
      </label>
      <select id={id} className="model-switch__select t-caption" value={list.data.active} disabled={busy} onChange={(event) => void pick(event.target.value)}>
        {models.map((model) => (
          <option key={model.id} value={model.id}>
            {model.label}
          </option>
        ))}
      </select>
    </div>
  );
}
