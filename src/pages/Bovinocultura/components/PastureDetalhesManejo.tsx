import React from 'react';
import {
  SITUACAO_LABEL,
  calendarioRotacao,
  capacidadeNaEstacaoUA,
  custoDoPasto,
  degradacaoInfo,
  estacaoDoAno,
  situacaoOperacional,
  statusInconsistente,
} from '../../../utils/pastagem';
import { useParametrosPecuaria } from '../../../hooks/useParametrosPecuaria';
import { usePastoMaquinario } from '../hooks/usePastoMaquinario';

const brl = (n: number) =>
  n.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL', maximumFractionDigits: 0 });

const dataCurta = (d: Date) => d.toLocaleDateString('pt-BR', { day: '2-digit', month: '2-digit' });

const linha: React.CSSProperties = { fontSize: 11, lineHeight: 1.5, opacity: 0.85 };

/**
 * Linhas extras do card do pasto: calendário de rotação, degradação, situação real,
 * capacidade na seca, custo e contorno. Só renderiza o que o pasto tem.
 */
export const PastureDetalhesManejo: React.FC<{ pasto: any }> = ({ pasto }) => {
  const { mesSecaInicio, mesSecaFim, capacidadeSecaPct } = useParametrosPecuaria();
  const maquinarioPorPasto = usePastoMaquinario();
  const seca = { mesSecaInicio, mesSecaFim, capacidadeSecaPct };
  const estacao = estacaoDoAno(new Date(), seca);
  const calendario = calendarioRotacao(pasto);
  const degradacao = degradacaoInfo(pasto.nivel_degradacao);
  const inconsistencia = statusInconsistente(pasto);
  const situacao = situacaoOperacional(pasto);
  const custo = custoDoPasto(pasto);
  const capacidadeSeca = capacidadeNaEstacaoUA(pasto, 'seca', seca);
  const capacidadeAguas = capacidadeNaEstacaoUA(pasto, 'aguas');
  const uaAlocada = Number(pasto.ua_alocada) || 0;
  const acimaDaEstacao = estacao === 'seca' && capacidadeSeca > 0 && uaAlocada > capacidadeSeca;

  const linhas: { chave: string; node: React.ReactNode }[] = [];

  if (calendario) {
    linhas.push({
      chave: 'rotacao',
      node: (
        <>
          Piquete {calendario.piqueteAtual}/{calendario.totalPiquetes} ·{' '}
          {calendario.diasParaTroca === 1
            ? 'troca amanhã'
            : `troca em ${calendario.diasParaTroca} dias`}{' '}
          ({dataCurta(calendario.proximaTroca)})
        </>
      ),
    });
  }

  if (degradacao) {
    linhas.push({
      chave: 'degradacao',
      node: (
        <span style={{ color: degradacao.cor, fontWeight: 700 }}>
          Degradação {degradacao.label.toLowerCase()}
        </span>
      ),
    });
  }

  if (inconsistencia) {
    linhas.push({
      chave: 'situacao',
      node: (
        <span style={{ color: '#d97706' }}>
          {inconsistencia} (situação real: {SITUACAO_LABEL[situacao].toLowerCase()})
        </span>
      ),
    });
  }

  if (capacidadeAguas > 0) {
    linhas.push({
      chave: 'capacidade',
      node: (
        <span style={acimaDaEstacao ? { color: '#dc2626', fontWeight: 700 } : undefined}>
          Capacidade na {estacao === 'seca' ? 'seca' : 'época das águas'}:{' '}
          {(estacao === 'seca' ? capacidadeSeca : capacidadeAguas).toFixed(1)} UA
          {acimaDaEstacao ? ' — acima do que o pasto sustenta na seca' : ''}
        </span>
      ),
    });
  }

  if (custo.manutencaoHaAno !== null) {
    linhas.push({
      chave: 'custo',
      node: (
        <>
          Manutenção {brl(custo.manutencaoHaAno)}/ha/ano
          {custo.manutencaoUaAno !== null ? ` · ${brl(custo.manutencaoUaAno)}/UA/ano` : ''}
        </>
      ),
    });
  }

  const maq = maquinarioPorPasto[pasto.id];
  if (maq && (maq.custo > 0 || maq.horas > 0 || maq.km > 0)) {
    const uso = [
      maq.horas > 0 ? `${maq.horas.toFixed(1).replace('.', ',')} h` : '',
      maq.km > 0 ? `${maq.km.toFixed(0)} km` : '',
    ]
      .filter(Boolean)
      .join(' + ');
    linhas.push({
      chave: 'maquinario',
      node: (
        <>
          Maquinário (12 meses): {brl(maq.custo)} · {uso}
          {maq.semCusto > 0 ? ` · ${maq.semCusto} apontamento(s) sem custo` : ''}
        </>
      ),
    });
  }

  if (Array.isArray(pasto.poligono) && pasto.poligono.length >= 3) {
    linhas.push({
      chave: 'poligono',
      node: <>Contorno importado ({pasto.poligono.length} pontos)</>,
    });
  }

  if (linhas.length === 0) {
    return null;
  }
  return (
    <div style={{ marginTop: 4 }}>
      {linhas.map((l) => (
        <div key={l.chave} className="card-type-meta" style={linha}>
          {l.node}
        </div>
      ))}
    </div>
  );
};
