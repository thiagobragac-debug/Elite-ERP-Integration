import { concordar, quantos } from '../../../lib/concordar';
import React from 'react';
import {
  SITUACAO_LABEL,
  calendarioRotacao,
  capacidadeNaEstacaoUA,
  custoDoPasto,
  degradacaoInfo,
  estacaoDoAno,
  ocupacaoReal,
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
  const ocupacao = ocupacaoReal({ ...pasto, cabecas: pasto.cabecas_alocadas });
  // Calendário teórico só quando não há nenhuma movimentação registrada para medir.
  const calendario = ocupacao.situacao === 'sem_registro' ? calendarioRotacao(pasto) : null;
  const degradacao = degradacaoInfo(pasto.nivel_degradacao);
  const inconsistencia = statusInconsistente(pasto);
  const situacao = situacaoOperacional(pasto);
  const custo = custoDoPasto(pasto);
  const capacidadeSeca = capacidadeNaEstacaoUA(pasto, 'seca', seca);
  const capacidadeAguas = capacidadeNaEstacaoUA(pasto, 'aguas');
  const uaAlocada = Number(pasto.ua_alocada) || 0;
  const acimaDaEstacao = estacao === 'seca' && capacidadeSeca > 0 && uaAlocada > capacidadeSeca;

  const linhas: { chave: string; node: React.ReactNode }[] = [];

  if (ocupacao.situacao !== 'sem_registro') {
    linhas.push({
      chave: 'ocupacao',
      node: (
        <span
          style={
            ocupacao.passouDoAlvo
              ? { color: '#d97706', fontWeight: 700 }
              : ocupacao.prontoParaEntrar
                ? { color: '#16a34a', fontWeight: 700 }
                : undefined
          }
        >
          {ocupacao.texto}
          {pasto.modulo ? ` · módulo ${pasto.modulo}` : ''}
        </span>
      ),
    });
  }

  if (pasto.ultima_altura_cm) {
    const alvo =
      pasto.ultima_altura_momento === 'SAIDA' ? pasto.altura_saida_cm : pasto.altura_entrada_cm;
    linhas.push({
      chave: 'altura',
      node: (
        <>
          Capim: {Number(pasto.ultima_altura_cm)} cm
          {pasto.ultima_altura_momento === 'ENTRADA'
            ? ' na entrada'
            : pasto.ultima_altura_momento === 'SAIDA'
              ? ' na saída'
              : ''}
          {pasto.ultima_altura_em
            ? ` (${new Date(`${pasto.ultima_altura_em}T12:00:00`).toLocaleDateString('pt-BR')})`
            : ''}
          {alvo ? ` · referência ${Number(alvo)} cm` : ''}
        </>
      ),
    });
  }

  if (calendario) {
    linhas.push({
      chave: 'rotacao',
      node: (
        <>
          Piquete {calendario.piqueteAtual}/{calendario.totalPiquetes} ·{' '}
          {calendario.diasParaTroca === 1
            ? 'troca amanhã'
            : `troca em ${quantos(calendario.diasParaTroca, 'dia', 'dias')}`}{' '}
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
          {(estacao === 'seca' ? capacidadeSeca : capacidadeAguas).toLocaleString('pt-BR', {
            maximumFractionDigits: 1,
          })}{' '}
          UA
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

  if (custo.manutencaoRealizada12m !== null) {
    linhas.push({
      chave: 'custo-realizado',
      node: (
        <>
          Manejos realizados (12 meses): {brl(custo.manutencaoRealizada12m)}
          {custo.manutencaoRealizadaHa12m !== null
            ? ` · ${brl(custo.manutencaoRealizadaHa12m)}/ha`
            : ''}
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
          {maq.semCusto > 0 ? concordar(` · ${maq.semCusto} apontamento(s) sem custo`) : ''}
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
    <div
      className="card-detalhes"
      ref={(el) => {
        // cortado em 4 linhas no cartão: o texto inteiro aparece ao passar o mouse
        if (el) {
          el.title = Array.from(el.children, (l) => l.textContent).join('\n');
        }
      }}
    >
      {linhas.map((l) => (
        <div key={l.chave} className="card-type-meta" style={linha}>
          {l.node}
        </div>
      ))}
    </div>
  );
};
