import React, { useMemo, useState } from 'react';
import { Download } from 'lucide-react';
import { exportToExcel } from '../../../../utils/export';
import { getTodayStr } from '../../../../utils/date';
import {
  concepcaoPor,
  ordemDeParto,
  quebraPorGrupo,
  resumoEstacao,
  type FatoMatriz,
  type Razao,
} from '../../../../utils/estacaoMonta';
import { nomeDaCategoria, palavraDoPapel, regrasDoAnimal } from '../../../../constants/especies';
import { useCriacao } from '../../../../hooks/useCriacao';
import { gestacaoLimiteDaEstacao, numero, pct, type AbaEstacaoProps } from './tipos';

type Quebra = 'ordem' | 'lote' | 'touro' | 'partida' | 'tecnico';
const QUEBRAS: { id: Quebra; rotulo: string }[] = [
  { id: 'ordem', rotulo: 'Ordem de parto' },
  { id: 'lote', rotulo: 'Lote' },
  { id: 'touro', rotulo: 'Touro da IATF' },
  { id: 'partida', rotulo: 'Partida do sêmen' },
  { id: 'tecnico', rotulo: 'Inseminador' },
];

interface Linha {
  rotulo: string;
  o_que: string;
  valor: string;
  conta: string;
  meta?: number | null;
  atual?: number | null;
}

/** "1 perda", "2 perdas": as palavras vêm como 'singular|plural'. */
const qtd = (n: number, palavras: string) => {
  const [um, varios] = palavras.split('|');
  return `${n} ${n === 1 ? um : varios}`;
};
const conta = (r: Razao, num: string, den: string) => `${qtd(r.num, num)} ÷ ${qtd(r.den, den)}`;

/** REP-17: matrizes que falharam na estação (lista de descarte): toque Vazia; com a estação encerrada, também as sem toque. */
export function falhadasDaEstacao(matrizes: FatoMatriz[], encerrada: boolean): FatoMatriz[] {
  return matrizes.filter(
    (m) => !m.data_saida && (m.toque === 'Vazia' || (encerrada && !m.toque && !m.parto_data))
  );
}

export const EstacaoIndicadores: React.FC<AbaEstacaoProps> = ({ estacao, fatos }) => {
  const hoje = getTodayStr();
  const { especieId } = useCriacao();
  const gestacaoLimite = gestacaoLimiteDaEstacao(especieId);
  const matriz = (nomeDaCategoria('matriz', especieId) ?? 'matriz').toLowerCase();
  const macho = palavraDoPapel('reprodutor', especieId);
  const nomeDaQuebra = (q?: { id: Quebra; rotulo: string }) =>
    q?.id === 'touro' ? `${macho.charAt(0).toUpperCase()}${macho.slice(1)} da IATF` : q?.rotulo;
  const cria = palavraDoPapel('cria_macho', especieId);
  const jovem = palavraDoPapel('jovem_femea', especieId);
  const jovens = palavraDoPapel('jovem_femea', especieId, true);
  const ajusteDias = regrasDoAnimal(especieId)?.desmamaAjusteDias ?? 205;
  const falhadas = useMemo(
    () => falhadasDaEstacao(fatos.matrizes, hoje > estacao.data_fim),
    [fatos.matrizes, estacao.data_fim, hoje]
  );
  const [quebra, setQuebra] = useState<Quebra>('ordem');
  const r = useMemo(
    () => resumoEstacao(fatos.matrizes, estacao, hoje, gestacaoLimite),
    [fatos.matrizes, estacao, hoje, gestacaoLimite]
  );

  const grupos: { titulo: string; linhas: Linha[] }[] = [
    {
      titulo: 'Da cobertura ao parto',
      linhas: [
        {
          rotulo: 'Taxa de serviço',
          o_que: 'Expostas que receberam ao menos uma IATF',
          valor: pct(r.servico.valor),
          conta: conta(r.servico, 'inseminada|inseminadas', 'exposta|expostas'),
        },
        {
          rotulo: 'Taxa de concepção da IATF',
          o_que: ['1ª', '2ª', '3ª ou mais']
            .map((n, i) =>
              r.concepcaoPorServico[i].den > 0
                ? `${n}: ${pct(r.concepcaoPorServico[i].valor)}`
                : null
            )
            .filter(Boolean)
            .join(' · '),
          valor: pct(r.concepcao.valor),
          conta: conta(
            r.concepcao,
            'prenhez|prenhezes',
            'inseminação com resposta|inseminações com resposta'
          ),
        },
        {
          rotulo: 'Taxa de prenhez',
          o_que: `${r.prenhasIatf} de IATF e ${r.prenhasTouro} de ${macho}`,
          valor: pct(r.prenhez.valor),
          conta: conta(r.prenhez, 'prenha|prenhas', 'exposta|expostas'),
          meta: estacao.meta_prenhez_pct,
          atual: r.prenhez.valor,
        },
        {
          rotulo: 'Perda gestacional',
          o_que:
            r.perdaGestacional.num === 0
              ? 'Nenhuma perda registrada'
              : `${qtd(r.abortos, 'aborto lançado|abortos lançados')}; as demais esvaziaram ou passaram do prazo de parir`,
          valor: pct(r.perdaGestacional.valor),
          conta: conta(
            r.perdaGestacional,
            'perda|perdas',
            'prenha no diagnóstico|prenhas no diagnóstico'
          ),
        },
      ],
    },
    {
      titulo: 'Do parto à desmama',
      linhas: [
        {
          rotulo: 'Taxa de natalidade',
          o_que: qtd(r.partos, 'parto na estação|partos na estação'),
          valor: pct(r.natalidade.valor),
          conta: conta(r.natalidade, 'nascido vivo|nascidos vivos', 'exposta|expostas'),
        },
        {
          rotulo: 'Mortalidade até a desmama',
          o_que: 'Crias baixadas por morte antes de desmamar',
          valor: pct(r.mortalidadeAteDesmama.valor),
          conta: conta(r.mortalidadeAteDesmama, 'morte|mortes', 'nascido vivo|nascidos vivos'),
        },
        {
          rotulo: 'Taxa de desmama',
          o_que:
            r.criasAoPe > 0
              ? `Parcial: ${qtd(r.criasAoPe, 'cria ainda ao pé|crias ainda ao pé')}`
              : '',
          valor: pct(r.desmama.valor),
          conta: conta(r.desmama, 'desmamado|desmamados', 'exposta|expostas'),
          meta: estacao.meta_desmama_pct,
          atual: r.desmama.valor,
        },
        {
          rotulo: `${cria.charAt(0).toUpperCase()}${cria.slice(1)} desmamado por ${matriz} exposta`,
          o_que:
            r.kg205PorExposta.valor !== null
              ? `Ajustado a ${ajusteDias} dias: ${numero(r.kg205PorExposta.valor, 1, ' kg')}${
                  r.desmamadasSemPeso > 0
                    ? ` · ${qtd(r.desmamadasSemPeso, 'desmamado sem peso|desmamados sem peso')}`
                    : ''
                }`
              : '',
          valor: numero(r.kgPorExposta.valor, 1, ' kg'),
          conta: `${numero(r.kgPorExposta.num, 0)} kg ÷ ${r.kgPorExposta.den} expostas`,
        },
        {
          rotulo: 'Intervalo entre partos',
          o_que: 'Média de quem já tinha parto anterior',
          valor: numero(r.intervaloEntrePartosDias.valor, 0, ' dias'),
          conta: qtd(r.intervaloEntrePartosDias.den, 'matriz|matrizes'),
        },
        {
          rotulo: 'Idade ao primeiro parto',
          o_que: r.idadePrimeiroParto
            ? `Média: ${numero(r.idadePrimeiroParto.media, 1, ' meses')}`
            : `Só ${jovens} com data de nascimento real`,
          valor: numero(r.idadePrimeiroParto?.mediana ?? null, 1, ' meses'),
          conta: `mediana de ${qtd(r.idadePrimeiroParto?.amostra ?? 0, `${jovem}|${jovens}`)}`,
        },
      ],
    },
  ];

  const porMatriz = quebra === 'ordem' || quebra === 'lote';
  const linhasQuebra = useMemo(
    () =>
      quebra === 'ordem' || quebra === 'lote'
        ? quebraPorGrupo(
            fatos.matrizes,
            estacao,
            hoje,
            quebra === 'ordem' ? ordemDeParto : (f: FatoMatriz) => f.lote ?? 'Sem lote',
            gestacaoLimite
          )
        : [],
    [quebra, fatos.matrizes, estacao, hoje, gestacaoLimite]
  );
  const linhasIa = useMemo(
    () =>
      quebra === 'ordem' || quebra === 'lote' ? [] : concepcaoPor(fatos.matrizes, hoje, quebra),
    [quebra, fatos.matrizes, hoje]
  );

  if (r.expostas === 0) {
    return <p className="estacao-aviso">Inclua as matrizes da estação para ver os indicadores.</p>;
  }

  const exportar = () =>
    exportToExcel(
      grupos.flatMap((g) =>
        g.linhas.map((l) => ({
          Indicador: l.rotulo,
          Resultado: l.valor,
          Meta: l.meta !== null && l.meta !== undefined ? pct(l.meta) : '',
          Cálculo: l.conta,
          Detalhe: l.o_que,
        }))
      ),
      `indicadores_${estacao.nome.replace(/[^\p{L}\p{N}]+/gu, '_')}`
    );

  return (
    <>
      <div className="estacao-barra">
        <p className="estacao-aviso">Tudo é dividido pelas {r.expostas} matrizes expostas.</p>
        <div style={{ flex: 1 }} />
        <button type="button" className="secondary-btn" onClick={exportar}>
          <Download size={14} /> Exportar
        </button>
      </div>
      {grupos.map((g) => (
        <React.Fragment key={g.titulo}>
          <h4 className="estacao-titulo">{g.titulo}</h4>
          <div className="estacao-rolagem" style={{ maxHeight: 'none' }}>
            <table className="tabela-quadro estacao-tabela">
              <tbody>
                {g.linhas.map((l) => {
                  const abaixo =
                    l.meta !== null &&
                    l.meta !== undefined &&
                    l.atual !== null &&
                    l.atual !== undefined &&
                    l.atual < l.meta;
                  return (
                    <tr key={l.rotulo}>
                      <td>
                        {l.rotulo}
                        {l.o_que && <div className="fraco">{l.o_que}</div>}
                      </td>
                      <td className="num">
                        <strong style={{ fontSize: 16, color: abaixo ? '#b45309' : undefined }}>
                          {l.valor}
                        </strong>
                        {l.meta !== null && l.meta !== undefined && (
                          <div className="fraco">meta {pct(l.meta)}</div>
                        )}
                      </td>
                      <td className="num fraco">{l.conta}</td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        </React.Fragment>
      ))}

      <div className="tauze-controls-row">
        <label className="barra-campo">
          Comparar por
          <select
            className="tauze-input"
            aria-label="Comparar indicadores por"
            value={quebra}
            onChange={(e) => setQuebra(e.target.value as Quebra)}
          >
            {QUEBRAS.map((q) => (
              <option key={q.id} value={q.id}>
                {nomeDaQuebra(q)}
              </option>
            ))}
          </select>
        </label>
      </div>
      {!porMatriz && linhasIa.length === 0 ? (
        <p className="estacao-aviso">Nenhuma IATF com resposta nesta estação.</p>
      ) : (
        <div className="estacao-rolagem">
          <table className="tabela-quadro estacao-tabela">
            <thead>
              <tr>
                <th>{nomeDaQuebra(QUEBRAS.find((q) => q.id === quebra))}</th>
                {porMatriz ? (
                  <>
                    <th className="num">Expostas</th>
                    <th className="num">Prenhez</th>
                    <th className="num">Natalidade</th>
                    <th className="num">Desmama</th>
                    <th className="num">kg por exposta</th>
                  </>
                ) : (
                  <>
                    <th className="num">Inseminações</th>
                    <th className="num">Prenhezes</th>
                    <th className="num">Concepção</th>
                  </>
                )}
              </tr>
            </thead>
            <tbody>
              {porMatriz
                ? linhasQuebra.map((l) => (
                    <tr key={l.grupo}>
                      <td>{l.grupo}</td>
                      <td className="num">{l.expostas}</td>
                      <td className="num">{pct(l.prenhez.valor)}</td>
                      <td className="num">{pct(l.natalidade.valor)}</td>
                      <td className="num">{pct(l.desmama.valor)}</td>
                      <td className="num">{numero(l.kgPorExposta.valor, 1)}</td>
                    </tr>
                  ))
                : linhasIa.map((l) => (
                    <tr key={l.grupo}>
                      <td>{l.grupo}</td>
                      <td className="num">{l.inseminacoes}</td>
                      <td className="num">{l.concepcao.num}</td>
                      <td className="num">{pct(l.concepcao.valor)}</td>
                    </tr>
                  ))}
            </tbody>
          </table>
        </div>
      )}
      <div className="estacao-quebra" style={{ marginTop: 16 }}>
        <h4 style={{ fontSize: 13, fontWeight: 800 }}>Falhadas da estação ({falhadas.length})</h4>
        <p className="estacao-aviso">
          Lista de descarte: matrizes com toque vazio
          {hoje > estacao.data_fim ? ' ou sem toque' : ''}.
        </p>
        {falhadas.length > 0 && (
          <>
            <button
              type="button"
              className="secondary-btn"
              onClick={() =>
                void exportToExcel(
                  falhadas.map((m) => ({
                    Brinco: m.brinco,
                    Categoria: m.categoria ?? '',
                    Lote: m.lote ?? '',
                    Toque: m.toque ?? 'sem toque',
                    'Data do toque': m.toque_data ?? '',
                    Inseminações: m.inseminacoes?.length ?? 0,
                  })),
                  `falhadas-${estacao.nome}`
                )
              }
            >
              <Download size={14} /> Exportar lista
            </button>
            <ul
              style={{ listStyle: 'none', padding: 0, margin: '8px 0 0', display: 'grid', gap: 2 }}
            >
              {falhadas.map((m) => (
                <li key={m.id} style={{ fontSize: 12 }}>
                  <strong>#{m.brinco}</strong> · {m.categoria ?? '—'}
                  {m.lote ? ` · ${m.lote}` : ''} · {m.toque ?? 'sem toque'}
                </li>
              ))}
            </ul>
          </>
        )}
      </div>
    </>
  );
};
