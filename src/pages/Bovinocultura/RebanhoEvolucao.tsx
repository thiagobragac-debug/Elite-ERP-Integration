import { concordar, quantos } from '../../lib/concordar';
import React, { useMemo, useState } from 'react';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { useConfirm } from '../../contexts/ConfirmContext';
import { usePermissions } from '../../hooks/usePermissions';
import { Beef, LogIn, LogOut, Scale } from 'lucide-react';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { CartoesSemDados } from '../../components/Cards/CartoesSemDados';
import { BotaoExportar, type FormatoExportacao } from '../../components/DataTable/BotaoExportar';
import { TabelaResumo } from '../../components/DataTable/TabelaResumo';
import { FalhaAoCarregar } from '../../components/Feedback/FalhaAoCarregar';
import { TableSkeleton } from '../../components/Feedback/Skeleton';
import { supabase } from '../../lib/supabase';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { filtroDeEspecie } from '../../constants/especies';
import { formatDateBR, getTodayStr } from '../../utils/date';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { rotuloEra, type EraAnimal } from '../../utils/animalUtils';

interface LinhaEvolucao {
  sexo: string;
  era: EraAnimal;
  saldo_inicial: number;
  /** REB-10: rebanho que a fazenda já tinha quando começou a usar o sistema */
  implantacao?: number;
  nascimentos: number;
  compras: number;
  transferencias_entrada: number;
  outras_entradas: number;
  /** fez aniversário de faixa dentro do período (13, 25 ou 37 meses) */
  mudanca_entrada?: number;
  mortes: number;
  vendas: number;
  abates: number;
  extravios: number;
  transferencias_saida: number;
  outras_saidas: number;
  mudanca_saida?: number;
  saldo_final: number;
  diferenca: number;
}

interface Evolucao {
  linhas: LinhaEvolucao[];
  totais: Omit<LinhaEvolucao, 'sexo' | 'era'>;
  sem_data_saida: number;
}

const COLUNAS: { chave: keyof Omit<LinhaEvolucao, 'sexo' | 'era'>; rotulo: string }[] = [
  { chave: 'saldo_inicial', rotulo: 'Saldo inicial' },
  { chave: 'implantacao', rotulo: '+ Saldo de implantação' },
  { chave: 'nascimentos', rotulo: '+ Nascimentos' },
  { chave: 'compras', rotulo: '+ Compras' },
  { chave: 'transferencias_entrada', rotulo: '+ Transf. entrada' },
  { chave: 'outras_entradas', rotulo: '+ Outras entradas' },
  { chave: 'mudanca_entrada', rotulo: '+ Mudou de faixa' },
  { chave: 'mortes', rotulo: '− Mortes' },
  { chave: 'vendas', rotulo: '− Vendas' },
  { chave: 'abates', rotulo: '− Abates' },
  { chave: 'extravios', rotulo: '− Extravios' },
  { chave: 'transferencias_saida', rotulo: '− Transf. saída' },
  { chave: 'outras_saidas', rotulo: '− Outras saídas' },
  { chave: 'mudanca_saida', rotulo: '− Mudou de faixa' },
  { chave: 'saldo_final', rotulo: '= Saldo final' },
];

const primeiroDiaDoMes = () => `${getTodayStr().slice(0, 8)}01`;
const rotuloSexo = (s: string) => (s === 'M' ? 'Machos' : s === 'F' ? 'Fêmeas' : 'N/I');

/**
 * Evolução do rebanho (REB-15): saldo inicial + nascimentos + compras − mortes − vendas = saldo final,
 * por sexo e era. É o mesmo cálculo que o fechamento do mês usa (rebanho_fechar_periodo).
 */
export const RebanhoEvolucao: React.FC = () => {
  const { activeFarmId, activeTenantId, especieId } = useFarmFilter();
  const [ini, setIni] = useState(primeiroDiaDoMes());
  const [fim, setFim] = useState(getTodayStr());

  const { confirm } = useConfirm();
  const { can } = usePermissions();
  const qc = useQueryClient();

  // REB-10: rebanho importado antes de existir a opção "a fazenda já tinha" aparecia como nascimento
  const marcarImplantacao = async (marcar: boolean) => {
    if (!activeFarmId) {
      toast.error('Escolha a fazenda no menu antes de definir o saldo de implantação.');
      return;
    }
    const ok = await confirm({
      title: marcar ? 'Marcar saldo de implantação' : 'Desfazer saldo de implantação',
      description: marcar
        ? `Os animais desta fazenda cadastrados até ${formatDateBR(fim)}, fora os de compra e de parto registrados no sistema, passam a contar como rebanho que a fazenda já tinha. A data de nascimento e o histórico deles não mudam.`
        : `Os animais cadastrados até ${formatDateBR(fim)} voltam a contar pela origem informada no cadastro.`,
      confirmText: marcar ? 'Marcar' : 'Desfazer',
      cancelText: 'Cancelar',
      variant: 'primary',
    });
    if (!ok) {
      return;
    }
    const { data: n, error: e } = await supabase.rpc('rebanho_marcar_implantacao', {
      p_fazenda_id: activeFarmId,
      p_ate: fim,
      p_marcar: marcar,
    });
    if (e) {
      toast.error(e.message);
      return;
    }
    toast.success(
      Number(n) === 1 ? '1 animal atualizado.' : `${Number(n || 0)} animais atualizados.`
    );
    void qc.invalidateQueries({ queryKey: ['rebanho_evolucao'] });
  };

  const periodoOk = !!ini && !!fim && ini <= fim;
  const { data, isLoading, error, refetch } = useQuery({
    queryKey: [
      'rebanho_evolucao',
      activeTenantId,
      activeFarmId,
      ini,
      fim,
      ...(especieId ? [especieId] : []),
    ],
    enabled: !!activeTenantId && periodoOk,
    queryFn: async () => {
      const { data: r, error: e } = await supabase.rpc('rebanho_evolucao', {
        p_fazenda_id: (activeFarmId || null) as any,
        p_ini: ini,
        p_fim: fim,
        ...filtroDeEspecie(especieId),
      });
      if (e) {
        throw e;
      }
      return r as unknown as Evolucao;
    },
  });

  const linhasExport = useMemo(() => {
    if (!data) {
      return [];
    }
    const linha = (rotulo: string, l: Omit<LinhaEvolucao, 'sexo' | 'era'>) => ({
      Grupo: rotulo,
      ...Object.fromEntries(COLUNAS.map((c) => [c.rotulo, l[c.chave] ?? 0])),
      Diferença: l.diferenca,
    });
    return [
      ...data.linhas.map((l) => linha(`${rotuloSexo(l.sexo)} · ${rotuloEra(l.era)}`, l)),
      linha('TOTAL', data.totais),
    ];
  }, [data]);

  const nome = `evolucao_rebanho_${ini}_${fim}`;
  const exportar = (formato: FormatoExportacao) => {
    if (formato === 'csv') {
      exportToCSV(linhasExport, nome);
    } else if (formato === 'excel') {
      void exportToExcel(linhasExport, nome);
    } else {
      void exportToPDF(linhasExport, nome, 'Evolução do rebanho');
    }
  };

  const tot = data?.totais;
  const entradas = tot
    ? (tot.implantacao ?? 0) +
      tot.nascimentos +
      tot.compras +
      tot.transferencias_entrada +
      tot.outras_entradas
    : 0;
  const saidas = tot
    ? tot.mortes +
      tot.vendas +
      tot.abates +
      tot.extravios +
      tot.transferencias_saida +
      tot.outras_saidas
    : 0;

  // coluna sem nenhum movimento no período só alarga a tabela; a exportação traz todas
  const colunasDaTela = COLUNAS.filter(
    (c) =>
      c.chave === 'saldo_inicial' ||
      c.chave === 'saldo_final' ||
      !!tot?.[c.chave] ||
      data?.linhas.some((l) => !!l[c.chave])
  );
  const numeroDaLinha = (n: number) => n.toLocaleString('pt-BR');

  return (
    <div className="animate-slide-up">
      <header className="page-header">
        <Breadcrumb
          paths={[
            { label: 'Rebanho', href: '/rebanho/dashboard' },
            { label: 'Evolução do rebanho' },
          ]}
        />
        <h1 className="page-title">Evolução do rebanho</h1>
        <p className="page-subtitle">
          Quantas cabeças havia, quantas entraram, saíram e ficaram, por sexo e idade.
        </p>
        {can('bovinocultura_animais', 'write') && (
          <div className="page-actions">
            <button
              type="button"
              className="glass-btn secondary"
              title={`Animais cadastrados até ${formatDateBR(fim)} deixam de contar como saldo de implantação`}
              onClick={() => void marcarImplantacao(false)}
            >
              Desfazer implantação
            </button>
            <button
              type="button"
              className="glass-btn secondary"
              title="Use quando o rebanho que a fazenda já tinha aparece como nascimento ou outra entrada"
              onClick={() => void marcarImplantacao(true)}
            >
              Marcar saldo de implantação
            </button>
          </div>
        )}
      </header>

      {tot ? (
        <div className="next-gen-kpi-grid">
          <TauzeStatCard
            label="Saldo inicial"
            value={numeroDaLinha(tot.saldo_inicial)}
            subtitle={`Cabeças em ${formatDateBR(ini)}`}
            icon={Beef}
            color="#3b82f6"
          />
          <TauzeStatCard
            label="Entradas"
            value={numeroDaLinha(entradas)}
            subtitle={
              tot.implantacao
                ? `${numeroDaLinha(tot.implantacao)} do saldo de implantação`
                : `${quantos(tot.nascimentos, 'nascimento', 'nascimentos')} · ${quantos(tot.compras, 'compra', 'compras')}`
            }
            icon={LogIn}
            color="#10b981"
          />
          <TauzeStatCard
            label="Saídas"
            value={numeroDaLinha(saidas)}
            subtitle={`${quantos(tot.mortes, 'morte', 'mortes')} · ${quantos(tot.vendas + tot.abates, 'vendida ou abatida', 'vendidas ou abatidas')}`}
            icon={LogOut}
            color="#ef4444"
          />
          <TauzeStatCard
            label="Saldo final"
            value={numeroDaLinha(tot.saldo_final)}
            subtitle={`Cabeças em ${formatDateBR(fim)}`}
            icon={Scale}
            color="#f59e0b"
          />
        </div>
      ) : (
        <CartoesSemDados
          rotulos={['Saldo inicial', 'Entradas', 'Saídas', 'Saldo final']}
          carregando={isLoading}
          falhou={!!error}
        />
      )}

      <div className="tauze-controls-row">
        <div className="barra-campo">
          <label htmlFor="evo-ini">De</label>
          <input
            id="evo-ini"
            type="date"
            className="tauze-input"
            value={ini}
            max={fim || undefined}
            onChange={(e) => setIni(e.target.value)}
          />
        </div>
        <div className="barra-campo">
          <label htmlFor="evo-fim">Até</label>
          <input
            id="evo-fim"
            type="date"
            className="tauze-input"
            value={fim}
            min={ini || undefined}
            max={getTodayStr()}
            onChange={(e) => setFim(e.target.value)}
          />
        </div>
        <div className="barra-folga" />
        <BotaoExportar aoExportar={exportar} desabilitado={linhasExport.length === 0} />
      </div>

      {!periodoOk && (
        <p role="alert" className="aviso-da-tela erro">
          A data inicial não pode ser maior que a final.
        </p>
      )}
      {error && (
        <div role="alert">
          <FalhaAoCarregar oQue="a evolução do rebanho" aoTentar={() => void refetch()} />
        </div>
      )}
      {isLoading && <TableSkeleton />}

      {data && tot && (
        <>
          {data.sem_data_saida > 0 && (
            <p role="alert" className="aviso-da-tela">
              {concordar(
                `${data.sem_data_saida} animal(is) fora do rebanho estão sem data de saída: a evolução não fecha enquanto isso não for corrigido.`
              )}
            </p>
          )}
          <TabelaResumo
            linhas={data.linhas}
            chave={(l) => `${l.sexo}-${l.era}`}
            vazio="Nenhum animal no rebanho neste período."
            comTotal
            colunas={[
              {
                titulo: 'Grupo',
                valor: (l) => `${rotuloSexo(l.sexo)} · ${rotuloEra(l.era)}`,
                total: 'Total',
              },
              ...colunasDaTela.map((c) => ({
                titulo: c.rotulo,
                numero: true,
                valor: (l: LinhaEvolucao) => numeroDaLinha(l[c.chave] ?? 0),
                total: numeroDaLinha(tot[c.chave] ?? 0),
              })),
              {
                titulo: 'Diferença',
                numero: true,
                valor: (l: LinhaEvolucao) => (
                  <span style={{ color: l.diferenca !== 0 ? '#ef4444' : undefined }}>
                    {numeroDaLinha(l.diferenca)}
                  </span>
                ),
                total: (
                  <span style={{ color: tot.diferenca !== 0 ? '#ef4444' : '#10b981' }}>
                    {numeroDaLinha(tot.diferenca)}
                  </span>
                ),
              },
            ]}
          />
          <p className="tabela-nota">
            Quem passa de 12, 24 ou 36 meses dentro do período muda de faixa: sai de uma linha e
            entra na outra. Colunas sem movimento ficam ocultas aqui e saem completas na exportação.
          </p>
        </>
      )}
    </div>
  );
};

export default RebanhoEvolucao;
