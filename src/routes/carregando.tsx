import { LoadingSkeleton } from '../components/Feedback/LoadingSkeleton';
import { EsperaDaTela } from '../components/Feedback/EsperaDaTela';

/** Espera das rotas enquanto o módulo abre: a moldura padrão da tela; formulário tem desenho próprio. */
export const S = (msg: string, variant: 'card' | 'table' | 'form' | 'chart' = 'table') =>
  variant === 'form' ? (
    <LoadingSkeleton variant="form" fullScreen={true} message={msg} />
  ) : (
    <EsperaDaTela message={msg} modelo={variant === 'table' ? 'lista' : 'painel'} />
  );
