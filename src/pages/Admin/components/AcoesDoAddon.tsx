import React from 'react';
import { dataCurta } from '../../../utils/trocaDePlano';
import type { SituacaoAddon } from '../../../utils/addons';

interface Props {
  situacao: SituacaoAddon;
  /** cancelado: até quando o módulo ainda vale (fim do ciclo já pago) */
  validoAte?: string | null;
  /** pendente: existe uma fatura em aberto para pagar */
  podePagar?: boolean;
  ocupado?: boolean;
  onAdicionar: () => void;
  onCancelar: () => void;
  onPagar?: () => void;
}

const botao = (primario: boolean): React.CSSProperties => ({
  padding: '8px 16px',
  borderRadius: '8px',
  fontWeight: 700,
  fontSize: '12px',
  border: 'none',
  cursor: 'pointer',
  ...(primario
    ? { background: 'hsl(var(--brand))', color: '#fff' }
    : { background: 'transparent', color: 'hsl(var(--text-secondary))' }),
});

/** SAAS-08: o que o cliente pode fazer com cada módulo extra, conforme a situação dele. */
export const AcoesDoAddon: React.FC<Props> = ({
  situacao,
  validoAte,
  podePagar,
  ocupado,
  onAdicionar,
  onCancelar,
  onPagar,
}) => {
  if (situacao === 'ativo') {
    return (
      <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
        <span
          style={{
            padding: '8px 16px',
            borderRadius: 8,
            fontWeight: 700,
            fontSize: 12,
            background: '#f0fdf4',
            color: '#10b981',
          }}
        >
          Adquirido
        </span>
        <button onClick={onCancelar} disabled={ocupado} style={botao(false)}>
          Cancelar
        </button>
      </div>
    );
  }
  if (situacao === 'pendente') {
    return (
      <div style={{ display: 'flex', alignItems: 'center', gap: 8, flexWrap: 'wrap' }}>
        <span style={{ fontSize: 12, fontWeight: 700, color: '#d97706' }}>
          Aguardando pagamento
        </span>
        {podePagar && onPagar && (
          <button onClick={onPagar} disabled={ocupado} style={botao(true)}>
            Pagar agora
          </button>
        )}
        <button onClick={onCancelar} disabled={ocupado} style={botao(false)}>
          Cancelar
        </button>
      </div>
    );
  }
  if (situacao === 'cancelado') {
    return (
      <div style={{ display: 'flex', alignItems: 'center', gap: 8, flexWrap: 'wrap' }}>
        <span style={{ fontSize: 12, fontWeight: 700, color: 'hsl(var(--text-secondary))' }}>
          Cancelado{validoAte ? ` · vale até ${dataCurta(validoAte)}` : ''}
        </span>
        <button onClick={onAdicionar} disabled={ocupado} style={botao(true)}>
          Voltar a contratar
        </button>
      </div>
    );
  }
  return (
    <button onClick={onAdicionar} disabled={ocupado} style={botao(true)}>
      Adicionar
    </button>
  );
};
