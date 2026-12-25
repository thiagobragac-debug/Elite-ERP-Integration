import React from 'react';
import { useQuery } from '@tanstack/react-query';
import { Search } from 'lucide-react';
import { DateInput } from '../../../components/Form/DateInput';
import { soDaEspecie } from '../../../constants/especies';
import { soDaTropa } from '../../../constants/sanidade';
import { supabase } from '../../../lib/supabase';
import { getTodayStr } from '../../../utils/date';
import { lerTudo } from '../../../utils/supabasePaging';
import type { FiltroRelatorio } from '../catalogo';
import { opcoesDePeriodo, resolverPeriodo } from '../periodo';

export type ValoresDosFiltros = Record<string, string>;
type Opcao = { valor: string; rotulo: string };

const consultas = {
  lote: (tenant: string, fazenda: string | null, especieId?: string) => {
    let q = soDaEspecie(
      supabase.from('lotes').select('id, nome').eq('tenant_id', tenant).is('deleted_at', null),
      especieId
    );
    if (fazenda) {
      q = q.eq('fazenda_id', fazenda);
    }
    return q.order('nome').order('id');
  },
  maquina: (tenant: string, fazenda: string | null) => {
    let q = supabase.from('maquinas').select('id, nome').eq('tenant_id', tenant);
    if (fazenda) {
      q = q.eq('fazenda_id', fazenda);
    }
    return q.order('nome').order('id');
  },
  conta: (tenant: string) =>
    supabase
      .from('contas_bancarias')
      .select('id, banco, descricao')
      .eq('tenant_id', tenant)
      .order('banco')
      .order('id'),
};

/** Opções que vêm do cadastro (lote, máquina e conta). */
export function useOpcoesDeFiltro(
  filtros: FiltroRelatorio[],
  tenantId: string | null,
  fazendaId: string | null,
  especieId?: string
): { opcoes: Record<string, Opcao[]>; falhou: boolean } {
  const { data, isError } = useQuery({
    queryKey: [
      'opcoes-filtro-relatorio',
      tenantId,
      fazendaId,
      filtros.map((f) => f.tipo).join(),
      ...(especieId ? [especieId] : []),
    ],
    enabled: !!tenantId && filtros.some((f) => f.tipo in consultas),
    queryFn: async () => {
      const pares = await Promise.all(
        filtros
          .filter((f) => f.tipo in consultas)
          .map(async (f) => {
            const { data: linhas, error } = await lerTudo<any>(
              consultas[f.tipo as keyof typeof consultas](
                tenantId as string,
                fazendaId,
                especieId
              ) as any
            );
            if (error) {
              throw new Error(error.message);
            }
            return [
              f.id,
              linhas.map((l) => ({
                valor: l.id as string,
                rotulo: (l.nome ?? [l.banco, l.descricao].filter(Boolean).join(' · ')) as string,
              })),
            ] as const;
          })
      );
      return Object.fromEntries(pares) as Record<string, Opcao[]>;
    },
  });
  const opcoes: Record<string, Opcao[]> = { ...data };
  for (const f of filtros) {
    if (f.opcoes) {
      opcoes[f.id] = f.opcoes.filter((o) => !soDaTropa(o.valor) || especieId === 'equino');
    }
  }
  return { opcoes, falhou: isError };
}

interface Props {
  filtros: FiltroRelatorio[];
  opcoes: Record<string, Opcao[]>;
  valores: ValoresDosFiltros;
  onChange: (valores: ValoresDosFiltros) => void;
  /** nenhum = o relatório é a posição de hoje */
  tipoPeriodo: 'intervalo' | 'data' | 'nenhum';
  exigePeriodo: boolean;
  periodo: string;
  /** o relatório tem um período próprio quando a pessoa não escolhe nenhum */
  periodoPadrao?: boolean;
  onPeriodo: (periodo: string) => void;
}

export const FiltrosDoRelatorio: React.FC<Props> = ({
  filtros,
  opcoes,
  valores,
  onChange,
  tipoPeriodo,
  exigePeriodo,
  periodo,
  periodoPadrao,
  onPeriodo,
}) => {
  const atual = resolverPeriodo(periodo);
  const [livre, setLivre] = React.useState(periodo.startsWith('custom:'));
  const [datas, setDatas] = React.useState({
    inicio: atual.dateStart ?? '',
    fim: atual.dateEnd ?? '',
  });
  const invertido = !!datas.inicio && !!datas.fim && datas.inicio > datas.fim;
  const mudarDatas = (novas: typeof datas) => {
    setDatas(novas);
    if (novas.inicio && novas.fim && novas.inicio <= novas.fim) {
      onPeriodo(`custom:${novas.inicio}:${novas.fim}`);
    }
  };
  if (filtros.length === 0 && tipoPeriodo === 'nenhum') {
    return null;
  }
  return (
    <div className="relatorio-filtros">
      {tipoPeriodo === 'data' && (
        <label>
          <span>Posição em</span>
          <DateInput
            className="tauze-input"
            value={atual.dateEnd ?? getTodayStr()}
            onChange={(e) => onPeriodo(e.target.value ? `data:${e.target.value}` : 'todos')}
          />
        </label>
      )}
      {tipoPeriodo === 'intervalo' && (
        <>
          <label>
            <span>Período</span>
            <select
              className="tauze-input"
              value={livre ? 'custom' : periodo}
              onChange={(e) => {
                const escolhido = e.target.value;
                setLivre(escolhido === 'custom');
                if (escolhido === 'custom') {
                  setDatas({ inicio: atual.dateStart ?? '', fim: atual.dateEnd ?? '' });
                } else {
                  onPeriodo(escolhido);
                }
              }}
            >
              {opcoesDePeriodo()
                .filter((o) => !exigePeriodo || o.id !== 'todos')
                .map((o) => (
                  <option key={o.id} value={o.id}>
                    {o.id === 'todos' && periodoPadrao ? 'Padrão do relatório' : o.rotulo}
                  </option>
                ))}
              <option value="custom">Escolher datas</option>
            </select>
          </label>
          {livre && (
            <>
              <label>
                <span>De</span>
                <DateInput
                  className="tauze-input"
                  value={datas.inicio}
                  onChange={(e) => mudarDatas({ ...datas, inicio: e.target.value })}
                />
              </label>
              <label>
                <span>Até</span>
                <DateInput
                  className="tauze-input"
                  value={datas.fim}
                  onChange={(e) => mudarDatas({ ...datas, fim: e.target.value })}
                />
              </label>
            </>
          )}
        </>
      )}
      {filtros.map((f) =>
        f.tipo === 'busca' ? (
          <label key={f.id} className="relatorio-busca">
            <span>Buscar</span>
            <div>
              <Search size={16} aria-hidden />
              <input
                type="search"
                className="tauze-input"
                placeholder={f.rotulo}
                value={valores[f.id] ?? ''}
                onChange={(e) => onChange({ ...valores, [f.id]: e.target.value })}
              />
            </div>
          </label>
        ) : (
          <label key={f.id}>
            <span>{f.rotulo}</span>
            <select
              className="tauze-input"
              value={valores[f.id] ?? ''}
              onChange={(e) => onChange({ ...valores, [f.id]: e.target.value })}
            >
              <option value="">{f.vazio ?? 'Todos'}</option>
              {(opcoes[f.id] ?? []).map((o) => (
                <option key={o.valor} value={o.valor}>
                  {o.rotulo}
                </option>
              ))}
            </select>
          </label>
        )
      )}
      {invertido && (
        <p role="alert" className="relatorio-filtros-erro">
          A data final é anterior à inicial.
        </p>
      )}
    </div>
  );
};
