import { KPISkeleton, Skeleton } from './Skeleton';

interface Props {
  message?: string;
  /** `lista`: cabeçalho, 4 cartões, barra e linhas. `painel`: cabeçalho, 4 cartões e um quadro. */
  modelo?: 'lista' | 'painel';
}

/**
 * O que aparece enquanto o módulo abre: a moldura padrão da tela (docs/padrao-telas.md), nas mesmas medidas.
 * Não desenha colunas: cada tela tem as suas, e mostrar umas para depois trocar por outras parece defeito.
 */
export function EsperaDaTela({ message = 'Carregando…', modelo = 'lista' }: Readonly<Props>) {
  return (
    <div className="espera-da-tela" role="status" aria-live="polite" aria-label={message}>
      <div className="page-header">
        <div className="tauze-breadcrumb">
          <Skeleton width={160} height={16} />
        </div>
        <div className="page-title">
          <Skeleton width="min(320px, 100%)" height="1em" />
        </div>
        <div className="page-actions">
          <Skeleton width={140} height={44} style={{ borderRadius: '14px' }} />
        </div>
        <div className="page-subtitle">
          <Skeleton width="min(520px, 100%)" height="1em" />
        </div>
      </div>

      <div className="next-gen-kpi-grid">
        {[0, 1, 2, 3].map((i) => (
          <KPISkeleton key={i} />
        ))}
      </div>

      {modelo === 'lista' ? (
        <>
          <div className="tauze-controls-row">
            <Skeleton height={48} style={{ borderRadius: '14px' }} />
          </div>
          <div className="modern-table-container espera-linhas">
            {[0, 1, 2, 3, 4, 5].map((i) => (
              <div key={i} className="skeleton-line" />
            ))}
          </div>
        </>
      ) : (
        <Skeleton height={360} style={{ borderRadius: '20px' }} />
      )}
    </div>
  );
}
