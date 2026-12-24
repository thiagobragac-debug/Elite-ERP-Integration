import { initAnalytics } from './analytics';
import { initSentry } from './sentry';
import { initWebVitals } from './webVitals';

export const observarVisita = () => {
  initSentry();
  void initAnalytics();
  initWebVitals();
};
