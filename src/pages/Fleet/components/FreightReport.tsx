import React, { useMemo, useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { ArrowLeft } from 'lucide-react';
import { supabase } from '../../../lib/supabase';
import { useFarmFilter } from '../../../hooks/useFarmFilter';
import { exportToCSV, exportToExcel, exportToPDF } from '../../../utils/export';
import { BotaoExportar, type FormatoExportacao } from '../../../components/DataTable/BotaoExportar';
import { TabelaResumo } from '../../../components/DataTable/TabelaResumo';
import { NumerosDeApoio } from '../../../components/Cards/NumerosDeApoio';
import { formatDateBR, getTodayStr } from '../../../utils/date';
import { unidadeMedidor } from '../../../utils/manutencaoFrota';
import { TIPOS_FRETE, type Frete } from '../hooks/useFreights';
import { buscarTodasAsLinhas } from '../utils/buscarTodas';
import {
  agruparFretes,
  custoPorCabeca,
  custoPorUso,
  type LinhaFrete,
  type UnidadeUso,
} from '../utils/freteRelatorio';

const brl = (n: number) => n.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
const num = (n: number) => n.toLocaleString('pt-BR', { maximumFractionDigits: 1 });

const Tabela: React.FC<{
  titulo: string;
  coluna: string;
  linhas: LinhaFrete[];
  mostraUso?: boolean;
}> = ({ titulo, coluna, linhas, mostraUso }) => (
  <TabelaResumo
    titulo={titulo}
    linhas={linhas}
    chave={(l) => l.chave}
    vazio="Sem dados no período."
    colunas={[
      { titulo: coluna, valor: (l) => l.chave },
      { titulo: 'Fretes', numero: true, valor: (l) => l.qtd },
      { titulo: 'Cabeças', numero: true, valor: (l) => num(l.cabecas) },
      ...(mostraUso
        ? [
            {
              titulo: 'Uso',
              numero: true,
              valor: (l: LinhaFrete) => `${num(l.uso)} ${l.unidade ?? ''}`,
            },
          ]
        : []),
      { titulo: 'Custo', numero: true, valor: (l) => brl(l.custo) },
      ...(mostraUso
        ? [
            {
              titulo: 'Custo por km ou hora',
              numero: true,
              valor: (l: LinhaFrete) =>
                custoPorUso(l) !== null ? `${brl(custoPorUso(l) as number)}/${l.unidade}` : '—',
            },
          ]
        : []),
      {
        titulo: 'Custo por cabeça',
        numero: true,
        valor: (l) => (custoPorCabeca(l) !== null ? brl(custoPorCabeca(l) as number) : '—'),
      },
    ]}
  />
);

/** Relatório de logística: custo dos fretes por tipo, transportadora, caminhão e destino, em um período. */
export const FreightReport: React.FC<{ onVoltar: () => void }> = ({ onVoltar }) => {
  const { activeFarmId, activeTenantId, isGlobalMode } = useFarmFilter();
  const hoje = getTodayStr();
  const [de, setDe] = useState(`${hoje.slice(0, 4)}-01-01`);
  const [ate, setAte] = useState(hoje);

  // o período é filtrado no servidor: todos os fretes do intervalo, não os 500 mais recentes
  const {
    data: busca,
    isLoading,
    error,
  } = useQuery({
    queryKey: ['frota_fretes_relatorio', activeTenantId, activeFarmId, isGlobalMode, de, ate],
    enabled: !!activeTenantId && (isGlobalMode || !!activeFarmId) && !!de && !!ate && de <= ate,
    queryFn: () =>
      buscarTodasAsLinhas<Frete>((ini, fim) => {
        let q = supabase
          .from('vw_frota_fretes')
          .select('*')
          .eq('tenant_id', activeTenantId)
          .gte('data', de)
          .lte('data', ate)
          .order('data', { ascending: false })
          .order('id')
          .range(ini, fim);
        // frete de compra/venda sem lote nem caminhão não tem fazenda: aparece em todas
        q = isGlobalMode ? q : q.or(`fazenda_id.eq.${activeFarmId},fazenda_id.is.null`);
        return q;
      }),
  });
  const filtrados = useMemo(() => busca?.linhas ?? [], [busca]);

  const { data: medidores = {} } = useQuery({
    queryKey: ['frota_fretes_medidores', activeTenantId],
    enabled: !!activeTenantId,
    queryFn: async () => {
      const { data } = await supabase
        .from('maquinas')
        .select('id, tipo_medidor')
        .eq('tenant_id', activeTenantId);
      const m: Record<string, UnidadeUso> = {};
      for (const x of data ?? []) {
        m[x.id as string] = unidadeMedidor(x);
      }
      return m;
    },
  });

  const tot = useMemo(() => {
    const prest = filtrados.filter((f) => f.tipo === 'PRESTACAO');
    return {
      qtd: filtrados.length,
      cabecas: filtrados.reduce((a, f) => a + Number(f.cabecas || 0), 0),
      custoComCabecas: filtrados
        .filter((f) => Number(f.cabecas || 0) > 0)
        .reduce((a, f) => a + Number(f.custo_total || 0), 0),
      custo: filtrados.reduce((a, f) => a + Number(f.custo_total || 0), 0),
      receita: prest.reduce((a, f) => a + Number(f.valor_cobrado || 0), 0),
      margem: prest.reduce((a, f) => a + Number(f.margem || 0), 0),
    };
  }, [filtrados]);

  const porTipo = useMemo(
    () => agruparFretes(filtrados, (f) => TIPOS_FRETE[f.tipo].rotulo),
    [filtrados]
  );
  const porTransp = useMemo(
    () =>
      agruparFretes(
        filtrados.filter((f) => f.transportadora_nome),
        (f) => f.transportadora_nome as string
      ),
    [filtrados]
  );
  const porCaminhao = useMemo(
    () =>
      agruparFretes(
        filtrados.filter((f) => f.maquina_nome),
        (f) => f.maquina_nome as string,
        (f) => (f.maquina_id ? (medidores[f.maquina_id] ?? null) : null)
      ),
    [filtrados, medidores]
  );
  const porDestino = useMemo(
    () => agruparFretes(filtrados, (f) => f.destino || 'Sem destino').slice(0, 15),
    [filtrados]
  );

  const exportar = (formato: FormatoExportacao) => {
    const dados = filtrados.map((f) => ({
      Data: formatDateBR(f.data),
      Tipo: TIPOS_FRETE[f.tipo].rotulo,
      Origem: f.origem || '',
      Destino: f.destino || '',
      Lote: f.lote_nome || '',
      Cabecas: f.cabecas ?? '',
      Caminhao: f.maquina_nome || '',
      Uso: f.uso ?? '',
      Operador: f.operador || '',
      Transportadora: f.transportadora_nome || '',
      'Custo terceiro': f.valor_terceiro,
      'Custo proprio': f.custo_proprio,
      'Custo total': f.custo_total,
      Cliente: f.cliente_nome || '',
      Cobrado: f.valor_cobrado,
      Margem: f.margem ?? '',
    }));
    const nome = `relatorio-fretes-${de}-a-${ate}`;
    if (formato === 'csv') {
      exportToCSV(dados, nome);
    } else if (formato === 'excel') {
      void exportToExcel(dados, nome);
    } else {
      void exportToPDF(dados, nome, 'Relatório de fretes');
    }
  };

  return (
    <div className="freight-report tela-em-coluna">
      <div className="tauze-controls-row">
        <button type="button" className="secondary-btn" onClick={onVoltar}>
          <ArrowLeft size={16} /> Voltar aos fretes
        </button>
        <label className="barra-campo">
          De
          <input
            className="tauze-input"
            type="date"
            value={de}
            max={ate}
            onChange={(e) => setDe(e.target.value)}
          />
        </label>
        <label className="barra-campo">
          Até
          <input
            className="tauze-input"
            type="date"
            value={ate}
            min={de}
            onChange={(e) => setAte(e.target.value)}
          />
        </label>
        <div className="barra-folga" />
        <BotaoExportar aoExportar={exportar} desabilitado={filtrados.length === 0} />
      </div>

      <NumerosDeApoio
        titulo="Fretes do período"
        itens={[
          { rotulo: 'Fretes', valor: String(tot.qtd) },
          { rotulo: 'Cabeças movimentadas', valor: num(tot.cabecas) },
          { rotulo: 'Custo total', valor: brl(tot.custo) },
          {
            rotulo: 'Custo por cabeça',
            valor: tot.cabecas > 0 ? brl(tot.custoComCabecas / tot.cabecas) : '---',
            detalhe: 'Só fretes com cabeças',
          },
          ...(tot.receita > 0
            ? [
                { rotulo: 'Cobrado de terceiros', valor: brl(tot.receita) },
                { rotulo: 'Margem do serviço', valor: brl(tot.margem) },
              ]
            : []),
        ]}
      />

      <Tabela titulo="Por tipo de frete" coluna="Tipo" linhas={porTipo} />
      <Tabela titulo="Por transportadora" coluna="Transportadora" linhas={porTransp} />
      <Tabela titulo="Por caminhão próprio" coluna="Caminhão" linhas={porCaminhao} mostraUso />
      <Tabela titulo="Principais destinos" coluna="Destino" linhas={porDestino} />
      {isLoading && <div className="sub-meta">Buscando os fretes do período…</div>}
      {error && <div className="sub-meta">Não foi possível carregar os fretes do período.</div>}
      {busca?.truncado && (
        <div className="sub-meta">
          Período muito grande: mostrando os primeiros 50.000 fretes. Reduza o período.
        </div>
      )}
    </div>
  );
};
