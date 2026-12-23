import { LoadingSkeleton } from '../components/Feedback/LoadingSkeleton';

/** Fallback de Suspense das rotas: esqueleto em tela cheia com a mensagem do módulo. */
export const S = (msg: string, variant: 'card' | 'table' | 'form' | 'chart' = 'table') => (
  <LoadingSkeleton variant={variant} fullScreen={true} message={msg} />
);
