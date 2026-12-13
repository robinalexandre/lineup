/** How a model is named on screen: how it answers, and its line under the name. */

import type { Model } from '../../api/models';
import { modelsCopy as copy } from './copy';

export function engineName(engine: string): string {
  return engine in copy.engine ? copy.engine[engine as keyof typeof copy.engine] : copy.engineOther;
}

/** Provider, how it answers and the model, on one line. */
export function modelLine(model: Model): string {
  const name = model.model ?? (model.engine === 'api' ? '' : copy.planDefault);
  return [model.provider_name, engineName(model.engine), name].filter(Boolean).join(' · ');
}
