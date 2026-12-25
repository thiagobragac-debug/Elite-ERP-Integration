import { concordar, quantos } from '../../lib/concordar';
import React, { useMemo, useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { Beef, FileText, PieChart, Skull, TrendingUp } from 'lucide-react';
import { supabase } from '../../lib/supabase';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { CartoesSemDados } from '../../components/Cards/CartoesSemDados';
import { NumerosDeApoio } from '../../components/Cards/NumerosDeApoio';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { filtroDeEspecie } from '../../constants/especies';
import { getTodayStr } from '../../utils/date';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { rotuloEra, type EraAnimal } from '../../utils/animalUtils';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { BotaoExportar, type FormatoExportacao } from '../../components/DataTable/BotaoExportar';
import { TabelaResumo } from '../../components/DataTable/TabelaResumo';

interface LinhaEstoque {
  sexo: string;
  era: EraAnimal;
  cabecas: number;
}

interface LinhaCategoria {
  sexo: string;
  era: EraAnimal;
  mortes: number;
  base: number;
  taxa_pct: number | null;
}

interface Indicadores {
  dias: number;
  rendimento_carcaca_pct: number;
  area_pastos_ha: number;
  sem_data_saida: number;
  estoque: { linhas: LinhaEstoque[]; total: number };
  mortalidade: {
    mortes: number;
    base: number;
    taxa_pct: number | null;
    por_categoria: LinhaCategoria[];
    por_causa: { causa: string; cabecas: number }[];
  };
  desfrute: {
    vendas: number;
    abates: number;
    rebanho_medio: number;
    taxa_pct: number | null;
  };
  lotacao: {
    ua_media: number | null;
    ua_confinada_media?: number | null;
    area_ha: number;
    ua_por_ha: number | null;
  };
  arrobas: {
    ganho_kg: number;
    total: number;
    por_ha: number | null;
    por_ha_ano: number | null;
    perdidas_morte?: number | null;
    perdidas_outras?: number | null;
  };
  saidas_comerciais: {
    cabecas: number;
    cabecas_com_idade: number;
    idade_media_meses: number | null;
    peso_medio_kg: number | null;
  };
}

const primeiroDiaDoAno = () => `${getTodayStr().slice(0, 4)}-01-01`;
const rotuloSexo = (s: string) => (s === 'M' ? 'Machos' : s === 'F' ? 'Fêmeas' : 'Não informado');
const SEM_DADOS = 'Sem dados';

const num = (v: number | null | undefined, casas = 1): string =>
  v === null || v === undefined || !Number.isFinite(Number(v))
    ? SEM_DADOS
    : Number(v).toLocaleString('pt-BR', {
        minimumFractionDigits: casas,
        maximumFractionDigits: casas,
      });
const pct = (v: number | null | undefined) =>
  v === null || v === undefined ? SEM_DADOS : `${num(v, 2)}%`;

const dataBR = (iso: string) => iso.split('-').reverse().join('/');

/**
 * Indicadores do rebanho (REB-42): estoque por era e sexo, mortalidade, desfrute, lotação média,
 * arrobas produzidas por hectare e idade/peso de quem saiu por venda ou abate.
 */
export const RebanhoIndicadores: React.FC = () => {
  const { activeFarmId, activeTenantId, especieId } = useFarmFilter();
  const [ini, setIni] = useState(primeiroDiaDoAno());
  const [fim, setFim] = useState(getTodayStr());

  const periodoOk = !!ini && !!fim && ini <= fim;
  const { data, isLoading, error } = useQuery({
    queryKey: [
      'rebanho_indicadores',
      activeTenantId,
      activeFarmId,
      ini,
      fim,
      ...(especieId ? [especieId] : []),
    ],
    enabled: !!activeTenantId && periodoOk,
    queryFn: async () => {
      const { data: r, error: e } = await supabase.rpc('rebanho_indicadores', {
        p_fazenda_id: (activeFarmId || null) as any,
        p_ini: ini,
        p_fim: fim,
        ...filtroDeEspecie(especieId),
      });
      if (e) {
        throw e;
      }
      return r as unknown as Indicadores;
    },
  });

  const linhasDeclaracao = useMemo(
    () =>
      (data?.estoque.linhas ?? []).map((l) => ({
        Sexo: rotuloSexo(l.sexo),
        Idade: rotuloEra(l.era),
        Cabeças: l.cabecas,
      })),
    [data]
  );

  const linhasExport = useMemo(() => {
    if (!data) {
      return [];
    }
    const i = (grupo: string, indicador: string, valor: string, detalhe = '') => ({
      Grupo: grupo,
      Indicador: indicador,
      Valor: valor,
      Detalhe: detalhe,
    });
    return [
      ...data.estoque.linhas.map((l) =>
        i('Estoque', `${rotuloSexo(l.sexo)} · ${rotuloEra(l.era)}`, String(l.cabecas), 'cabeças')
      ),
      i('Estoque', 'Total', String(data.estoque.total), 'cabeças'),
      i(
        'Mortalidade',
        'Taxa no período',
        pct(data.mortalidade.taxa_pct),
        `${quantos(data.mortalidade.mortes, 'morte', 'mortes')} em ${quantos(data.mortalidade.base, 'cabeça', 'cabeças')}`
      ),
      ...data.mortalidade.por_categoria.map((c) =>
        i(
          'Mortalidade por categoria',
          `${rotuloSexo(c.sexo)} · ${rotuloEra(c.era)}`,
          pct(c.taxa_pct),
          `${c.mortes} mortes em ${c.base}`
        )
      ),
      ...data.mortalidade.por_causa.map((c) =>
        i('Mortalidade por causa', c.causa, String(c.cabecas), 'cabeças')
      ),
      i(
        'Desfrute',
        'Taxa no período',
        pct(data.desfrute.taxa_pct),
        `${quantos(data.desfrute.vendas, 'venda', 'vendas')} e ${quantos(data.desfrute.abates, 'abate', 'abates')} em rebanho médio de ${num(data.desfrute.rebanho_medio, 1)}`
      ),
      i('Lotação', 'UA média', num(data.lotacao.ua_media, 2), 'UA = 450 kg de peso vivo'),
      i(
        'Lotação',
        'UA por hectare',
        num(data.lotacao.ua_por_ha, 2),
        `${num(data.lotacao.area_ha, 1)} ha de pasto`
      ),
      i(
        'Arrobas produzidas',
        'Total',
        num(data.arrobas.total, 1),
        `rendimento de carcaça ${data.rendimento_carcaca_pct}%`
      ),
      i('Arrobas perdidas', 'Por morte', num(data.arrobas.perdidas_morte ?? 0, 1)),
      i('Arrobas perdidas', 'Por roubo e doação', num(data.arrobas.perdidas_outras ?? 0, 1)),
      i('Arrobas produzidas', 'Por hectare', num(data.arrobas.por_ha, 2)),
      i('Arrobas produzidas', 'Por hectare por ano', num(data.arrobas.por_ha_ano, 2)),
      i(
        'Vendas e abates',
        'Idade média (meses)',
        num(data.saidas_comerciais.idade_media_meses, 1),
        quantos(data.saidas_comerciais.cabecas, 'cabeça', 'cabeças')
      ),
      i('Vendas e abates', 'Peso médio (kg)', num(data.saidas_comerciais.peso_medio_kg, 1)),
    ];
  }, [data]);

  const nome = `indicadores_rebanho_${ini}_${fim}`;
  const semDados = linhasExport.length === 0;
  const exportar = (formato: FormatoExportacao) => {
    if (formato === 'csv') {
      exportToCSV(linhasExport, nome);
    } else if (formato === 'excel') {
      void exportToExcel(linhasExport, nome);
    } else {
      void exportToPDF(linhasExport, nome, 'Indicadores do rebanho');
    }
  };

  return (
    <div className="animate-slide-up">
      <header className="page-header">
        <Breadcrumb
          paths={[
            { label: 'Rebanho', href: '/rebanho/dashboard' },
            { label: 'Indicadores do rebanho' },
          ]}
        />
        <h1 className="page-title">Indicadores do rebanho</h1>
        <p className="page-subtitle">
          Estoque por idade e sexo, mortalidade, desfrute, lotação e arrobas produzidas por hectare.
        </p>
        <div className="page-actions">
          <button
            className="glass-btn secondary"
            disabled={linhasDeclaracao.length === 0}
            onClick={() =>
              void exportToPDF(
                [
                  ...linhasDeclaracao,
                  { Sexo: 'TOTAL', Idade: '', Cabeças: data?.estoque.total ?? 0 },
                ],
                `declaracao_rebanho_${fim}`,
                `Declaração de rebanho em ${dataBR(fim)}`
              )
            }
          >
            <FileText size={16} /> Declaração de rebanho
          </button>
        </div>
      </header>

      {!data && (
        <CartoesSemDados
          rotulos={['Mortalidade', 'Desfrute', 'Lotação média', 'Arrobas produzidas']}
          carregando={isLoading}
          falhou={!!error}
        />
      )}

      {data && (
        <>
          <div className="next-gen-kpi-grid">
            <TauzeStatCard
              label="Mortalidade"
              value={pct(data.mortalidade.taxa_pct)}
              subtitle={`${data.mortalidade.mortes} mortes em ${quantos(data.mortalidade.base, 'cabeça', 'cabeças')}`}
              icon={Skull}
              color="#ef4444"
              periodLabel="No período"
            />
            <TauzeStatCard
              label="Desfrute"
              value={pct(data.desfrute.taxa_pct)}
              subtitle={`${quantos(data.desfrute.vendas, 'venda', 'vendas')} e ${quantos(data.desfrute.abates, 'abate', 'abates')} em rebanho médio de ${num(data.desfrute.rebanho_medio, 1)}`}
              icon={Beef}
              color="#3b82f6"
              periodLabel="No período"
            />
            <TauzeStatCard
              label="Lotação média"
              value={
                data.lotacao.ua_por_ha === null
                  ? SEM_DADOS
                  : `${num(data.lotacao.ua_por_ha, 2)} UA/ha`
              }
              subtitle={`${num(data.lotacao.ua_media, 1)} UA em ${num(data.lotacao.area_ha, 1)} ha de pasto${Number(data.lotacao.ua_confinada_media) > 0 ? ` (fora ${num(data.lotacao.ua_confinada_media!, 1)} UA confinadas)` : ''}`}
              trend="neutral"
              icon={PieChart}
              color="#f59e0b"
              periodLabel="No período"
            />
            <TauzeStatCard
              label="Arrobas produzidas"
              value={`${num(data.arrobas.total, 1)} @`}
              subtitle={`Rendimento de carcaça de ${data.rendimento_carcaca_pct}%`}
              icon={TrendingUp}
              color="#10b981"
              periodLabel="No período"
            />
          </div>
        </>
      )}

      <div className="tauze-controls-row">
        <div className="barra-campo">
          <label htmlFor="ind-ini">De</label>
          <input
            id="ind-ini"
            type="date"
            className="tauze-input"
            value={ini}
            max={fim || undefined}
            onChange={(e) => setIni(e.target.value)}
          />
        </div>
        <div className="barra-campo">
          <label htmlFor="ind-fim">Até</label>
          <input
            id="ind-fim"
            type="date"
            className="tauze-input"
            value={fim}
            min={ini || undefined}
            max={getTodayStr()}
            onChange={(e) => setFim(e.target.value)}
          />
        </div>
        <div className="barra-folga" />
        <BotaoExportar aoExportar={exportar} desabilitado={semDados} />
      </div>

      {!periodoOk && (
        <p role="alert" className="aviso-da-tela erro">
          A data inicial não pode ser maior que a final.
        </p>
      )}
      {error && (
        <p role="alert" className="aviso-da-tela erro">
          {(error as Error).message || 'Não foi possível calcular os indicadores.'}
        </p>
      )}

      {data && (
        <>
          {data.sem_data_saida > 0 && (
            <p role="alert" className="aviso-da-tela">
              {concordar(
                `${data.sem_data_saida} animal(is) fora do rebanho estão sem data de saída: os números do período podem ficar incompletos até isso ser corrigido.`
              )}
            </p>
          )}
          <NumerosDeApoio
            titulo="Outros números do período"
            itens={[
              {
                rotulo: 'Arrobas por hectare por ano',
                valor:
                  data.arrobas.por_ha_ano === null
                    ? SEM_DADOS
                    : `${num(data.arrobas.por_ha_ano, 2)} @/ha/ano`,
                detalhe:
                  data.arrobas.por_ha === null
                    ? 'Cadastre a área dos pastos'
                    : `${num(data.arrobas.por_ha, 2)} @/ha no período de ${data.dias} dias`,
              },
              {
                rotulo: 'Arrobas perdidas',
                valor: `${num(Number(data.arrobas.perdidas_morte ?? 0) + Number(data.arrobas.perdidas_outras ?? 0), 1)} @`,
                detalhe: `${num(Number(data.arrobas.perdidas_morte ?? 0), 1)} @ por morte · ${num(Number(data.arrobas.perdidas_outras ?? 0), 1)} @ por roubo e doação (não entram na produção)`,
              },
              {
                rotulo: 'Idade e peso de venda e abate',
                valor:
                  data.saidas_comerciais.cabecas === 0
                    ? SEM_DADOS
                    : `${num(data.saidas_comerciais.idade_media_meses, 1)} meses`,
                detalhe:
                  data.saidas_comerciais.cabecas === 0
                    ? 'Nenhuma venda ou abate no período'
                    : `Peso médio ${num(data.saidas_comerciais.peso_medio_kg, 1)} kg · ${quantos(data.saidas_comerciais.cabecas, 'cabeça', 'cabeças')}`,
              },
            ]}
          />

          <div className="quadros-lado-a-lado">
            <TabelaResumo
              titulo={`Estoque em ${dataBR(fim)}`}
              linhas={data.estoque.linhas}
              chave={(l) => `${l.sexo}-${l.era}`}
              vazio="Nenhum animal no rebanho nesta data."
              comTotal
              colunas={[
                { titulo: 'Sexo', valor: (l) => rotuloSexo(l.sexo), total: 'Total' },
                { titulo: 'Idade', valor: (l) => rotuloEra(l.era) },
                {
                  titulo: 'Cabeças',
                  numero: true,
                  valor: (l) => l.cabecas,
                  total: data.estoque.total,
                },
              ]}
            />
            <TabelaResumo
              titulo="Mortes por causa"
              linhas={data.mortalidade.por_causa}
              chave={(c) => c.causa}
              vazio="Nenhuma morte registrada no período."
              colunas={[
                { titulo: 'Causa', valor: (c) => c.causa },
                { titulo: 'Cabeças', numero: true, valor: (c) => c.cabecas },
              ]}
            />
          </div>
        </>
      )}

      {!data && !isLoading && !error && periodoOk && (
        <p style={{ fontSize: '13px', opacity: 0.7 }}>Escolha o período para ver os indicadores.</p>
      )}
    </div>
  );
};

export default RebanhoIndicadores;
