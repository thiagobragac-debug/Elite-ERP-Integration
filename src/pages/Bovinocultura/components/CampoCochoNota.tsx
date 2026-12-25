import React, { useState } from 'react';
import { DadosDaFicha } from '../../../components/Campo/DadosDaFicha';
import { MaisDados } from '../../../components/Campo/MaisDados';
import { CampoNumero } from '../../../components/Form/CampoNumero';
import { useParametrosPecuaria } from '../../../hooks/useParametrosPecuaria';
import { ajustePorNota, NOTAS_COCHO, type CochoLote } from '../../../utils/cocho';
import { useSalvarNotaCocho } from '../hooks/useSalvarNotaCocho';

interface Props {
  lote: CochoLote;
  data: string;
  tenantId: string;
  fazendaId: string | null;
  onFeito: () => void;
}

const comSinal = (v: number) =>
  v === 0 ? 'mantém o trato' : `trato ${v > 0 ? '+' : ''}${v.toLocaleString('pt-BR')}%`;

/** Nota do cocho no Campo: um toque na nota já grava, com o ajuste do próximo trato que ela pede. */
export const CampoCochoNota: React.FC<Props> = ({ lote, data, tenantId, fazendaId, onFeito }) => {
  const { ajusteCocho } = useParametrosPecuaria();
  const dada = lote.leitura_do_dia;
  const [ajuste, setAjuste] = useState('');
  const [observacao, setObservacao] = useState(dada?.observacao ?? '');
  const salvar = useSalvarNotaCocho({ tenantId, fazendaId, data });

  const nAjuste = Number(ajuste);
  const ajusteOk = ajuste === '' || (nAjuste >= -50 && nAjuste <= 50);
  const ajusteDa = (nota: number) => (ajuste === '' ? ajustePorNota(nota, ajusteCocho) : nAjuste);

  return (
    <div className="campo-form campo-painel">
      <div className="campo-ficha">
        <h2 className="campo-quem">{lote.nome}</h2>
        <DadosDaFicha
          dados={[
            { nome: 'Cabeças', valor: lote.cabecas.toLocaleString('pt-BR') },
            !!lote.base && {
              nome: 'Último dia tratado',
              valor: `${Number(lote.base.fornecido_kg).toLocaleString('pt-BR')} kg`,
            },
          ]}
        />
      </div>
      <div className="campo-acao">
        <div role="group" aria-label="Como está o cocho?">
          <div className="tauze-label">Como está o cocho?</div>
          <div className="campo-opcoes campo-notas">
            {NOTAS_COCHO.map((n) => (
              <button
                key={n.nota}
                type="button"
                aria-pressed={dada?.nota === n.nota}
                disabled={salvar.isPending || !ajusteOk}
                onClick={() =>
                  // quem já voltou antes de gravar não é levado de novo
                  salvar.mutate(
                    { lote, nota: n.nota, ajustePct: ajusteDa(n.nota), observacao },
                    { onSuccess: onFeito }
                  )
                }
              >
                <strong>{n.nota}</strong>
                <span>
                  {n.titulo}
                  <small>{n.descricao}</small>
                </span>
                <small>{comSinal(ajusteDa(n.nota))}</small>
              </button>
            ))}
          </div>
        </div>
        <MaisDados
          resumo={`${ajuste === '' ? 'Ajuste pela nota' : `Ajuste de ${ajuste}%`}, ${observacao ? 'com observação' : 'sem observação'}`}
        >
          <label>
            Ajuste do próximo trato (%)
            <CampoNumero
              min={-50}
              max={50}
              className="tauze-input"
              placeholder="Pela nota"
              value={ajuste}
              onChange={(e) => setAjuste(e.target.value)}
            />
          </label>
          <label>
            Observação
            <input
              className="tauze-input"
              maxLength={200}
              value={observacao}
              onChange={(e) => setObservacao(e.target.value)}
            />
          </label>
          {!ajusteOk && (
            <p className="campo-aviso" data-atencao>
              O ajuste vai de -50% a 50%.
            </p>
          )}
        </MaisDados>
      </div>
    </div>
  );
};
