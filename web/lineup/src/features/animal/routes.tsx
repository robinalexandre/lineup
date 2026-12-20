import type { RouteObject } from 'react-router';
import { AnimalScreen } from './AnimalScreen';

/** `/animal-translation`: the beta that learns one animal's sounds (no deep link). */
export const animalRoutes: RouteObject[] = [{ path: 'animal-translation', element: <AnimalScreen /> }];
