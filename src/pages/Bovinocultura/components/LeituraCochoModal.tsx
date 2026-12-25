import React, { useEffect, useState } from 'react';
import { useParametrosPecuaria } from '../../../hooks/useParametrosPecuaria';
import { useSalvarNotaCocho } from '../hooks/useSalvarNotaCocho';
import { ajustePorNota, NOTAS_COCHO, type CochoLote } from '../../../utils/cocho';
import { NutricaoDialogo } from './NutricaoDialogo';
import { CampoNumero } from '../../../components/Form/CampoNumero';

interface LeituraCochoModalProps {
  lote: CochoLote | null;
  data: string;
  tenantId: string | null;
  fazendaId?: string | null;
  onClose: () => void;
}

/** Nota do cocho do lote no dia. A nota sugere o ajuste; quem lê o cocho pode mudar. */
export const LeituraCochoModal: React.FC<LeituraCochoModalProps> = ({
  lote,
  data,
  tenantId,
  fazendaId = null,
  onClose,
}) => {
  const { ajusteCocho } = useParametrosPecuaria();
  const [nota, setNota] = useState<number | null>(null);
  const [ajuste, setAjuste] = useState('0');
  const [observacao, setObservacao] = useState('');

  useEffect(() => {
    if (lote) {
      const l = lote.leitura_do_dia;
      // eslint-disable-next-line react-hooks/set-state-in-effect -- carrega a leitura do lote ao abrir
      setNota(l ? l.nota : null);
      setAjuste(l ? String(l.ajuste_pct) : '0');
      setObservacao(l?.observacao || '');
    }
  }, [lote]);

  const salvar = useSalvarNotaCocho({ tenantId, fazendaId, data });

  if (!lote) {
    return null;
  }

  const nAjuste = Number(ajuste);
  const ajusteOk = ajuste.trim() !== '' && nAjuste >= -50 && nAjuste <= 50;

  return (
    <NutricaoDialogo
      titulo={`Nota do cocho · ${lote.nome}`}
      subtitulo={`Leitura de ${data.split('-').reverse().join('/')}, antes do primeiro trato`}
      confirmar="Salvar nota"
      ocupado={salvar.isPending}
      valido={nota != null && ajusteOk}
      onCancel={onClose}
      onConfirm={() =>
        salvar.mutate(
          { lote, nota: nota as number, ajustePct: nAjuste, observacao },
          { onSuccess: onClose }
        )
      }
    >
      <div
        role="radiogroup"
        aria-label="Nota"
        style={{ display: 'flex', flexDirection: 'column', gap: '6px' }}
      >
        {NOTAS_COCHO.map((n) => {
          const ativa = nota === n.nota;
          return (
            <button
              key={n.nota}
              type="button"
              role="radio"
              aria-checked={ativa}
              onClick={() => {
                setNota(n.nota);
                setAjuste(String(ajustePorNota(n.nota, ajusteCocho)));
              }}
              style={{
                display: 'flex',
                alignItems: 'center',
                gap: '12px',
                minHeight: '44px',
                padding: '8px 12px',
                borderRadius: '10px',
                border: `1px solid ${ativa ? 'hsl(217 91% 50%)' : 'hsl(var(--border))'}`,
                background: ativa ? 'hsl(217 91% 50% / 0.1)' : 'transparent',
                color: 'hsl(var(--text-main))',
                textAlign: 'left',
                cursor: 'pointer',
              }}
            >
              <span style={{ width: '24px', flexShrink: 0, fontSize: '16px', fontWeight: 800 }}>
                {n.nota}
              </span>
              <span style={{ fontSize: '13px' }}>
                <strong>{n.titulo}</strong>
                <span style={{ color: 'hsl(var(--text-muted))' }}> · {n.descricao}</span>
              </span>
            </button>
          );
        })}
      </div>
      <div className="tauze-field-group">
        <label className="tauze-label" htmlFor="cocho-ajuste">
          Ajuste do próximo trato (%)
        </label>
        <CampoNumero
          id="cocho-ajuste"
          min={-50}
          max={50}
          className="tauze-input"
          value={ajuste}
          onChange={(e) => setAjuste(e.target.value)}
        />
      </div>
      <div className="tauze-field-group">
        <label className="tauze-label" htmlFor="cocho-obs">
          Observação (opcional)
        </label>
        <input
          id="cocho-obs"
          type="text"
          maxLength={200}
          className="tauze-input"
          value={observacao}
          onChange={(e) => setObservacao(e.target.value)}
          placeholder="Ex.: choveu no cocho"
        />
      </div>
    </NutricaoDialogo>
  );
};
