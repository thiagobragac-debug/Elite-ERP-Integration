import React, { useMemo, useState } from 'react';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { AlertTriangle, ClipboardCheck, Eye, HeartPulse, Search, Syringe, X } from 'lucide-react';
import toast from 'react-hot-toast';
import { TauzeStatCard } from '../../../components/Cards/TauzeStatCard';
import { BotaoExportar, type FormatoExportacao } from '../../../components/DataTable/BotaoExportar';
import { ModernTable } from '../../../components/DataTable/ModernTable';
import { EmptyState } from '../../../components/Feedback/EmptyState';
import { FalhaAoCarregar } from '../../../components/Feedback/FalhaAoCarregar';
import { KPISkeleton } from '../../../components/Feedback/Skeleton';
import { palavraDoPapel } from '../../../constants/especies';
import { quantos } from '../../../lib/concordar';
import { supabase } from '../../../lib/supabase';
import { formatDateBR, hojeBrasilia } from '../../../utils/date';
import { exportToCSV, exportToExcel, exportToPDF } from '../../../utils/export';
import { quantia } from '../../../utils/format';
import { fetchAllRows } from '../../../utils/supabasePaging';
import {
  CORES_DA_MUCOSA,
  DIAS_AVALIACAO_VALE,
  filtrarVermes,
  resumoVermes,
  type FiltroVermes,
  type SituacaoVermes,
} from '../../../utils/verminose';
import { AvaliarVermesModal } from './AvaliarVermesModal';
import { QuickManejoModal } from './QuickManejoModal';

/** O manejo em massa grava até este tanto de animais por vez. */
const MAXIMO_POR_MANEJO = 500;

interface Props {
  tenantId: string;
  fazendaId: string | null;
  especieId: string;
  insertPayload: any;
  podeEscrever: boolean;
  /** As abas da Sanidade, que ficam na mesma barra dos filtros. */
  abas: React.ReactNode;
  avaliando: boolean;
  onAvaliar: (aberto: boolean) => void;
}

const Nota: React.FC<{ nota: number | null }> = ({ nota }) =>
  nota ? (
    <span
      title={`Mucosa ${CORES_DA_MUCOSA[nota]?.nome}`}
      style={{ display: 'inline-flex', alignItems: 'center', gap: 6, fontWeight: 700 }}
    >
      <span
        aria-hidden
        style={{
          width: 12,
          height: 12,
          borderRadius: 999,
          border: '1px solid hsl(var(--border))',
          background: CORES_DA_MUCOSA[nota]?.cor,
        }}
      />
      {nota}
    </span>
  ) : (
    <span>—</span>
  );

const situacao = (l: SituacaoVermes): { texto: string; classe: string } =>
  l.tratar
    ? { texto: 'Vermifugar', classe: 'warning' }
    : l.descarte
      ? { texto: 'Avaliar descarte', classe: 'stopped' }
      : l.nota
        ? { texto: 'Sem tratar', classe: 'active' }
        : { texto: 'Sem avaliação', classe: 'info' };

/** Sanidade > Vermes e anemia: só ovinos e caprinos. Trata quem precisa, e não o lote inteiro. */
export const VermesPainel: React.FC<Props> = ({
  tenantId,
  fazendaId,
  especieId,
  insertPayload,
  podeEscrever,
  abas,
  avaliando,
  onAvaliar,
}) => {
  const qc = useQueryClient();
  const hoje = hojeBrasilia();
  const [filtro, setFiltro] = useState<FiltroVermes>('todos');
  const [loteId, setLoteId] = useState('');
  const [busca, setBusca] = useState('');
  const [pagina, setPagina] = useState(1);
  const [marcados, setMarcados] = useState<string[]>([]);
  const [vermifugando, setVermifugando] = useState(false);

  const chave = ['verminose_situacao', tenantId, fazendaId, especieId];
  const {
    data: linhas = [],
    isLoading,
    error,
    refetch,
  } = useQuery({
    queryKey: chave,
    enabled: !!fazendaId,
    staleTime: 60_000,
    queryFn: () =>
      fetchAllRows<SituacaoVermes>(
        (de, ate) =>
          (supabase.rpc as any)('verminose_situacao', {
            p_fazenda_id: fazendaId,
            p_especie: especieId,
          })
            .order('brinco')
            .order('animal_id')
            .range(de, ate) as PromiseLike<{
            data: SituacaoVermes[] | null;
            error: { message: string } | null;
          }>
      ),
  });

  const lotes = useMemo(
    () =>
      [...new Map(linhas.map((l) => [l.lote_id ?? 'SEM_LOTE', l.lote ?? 'Sem lote']))].sort(
        (a, b) => a[1].localeCompare(b[1])
      ),
    [linhas]
  );
  const vistas = filtrarVermes(linhas, { filtro, loteId, busca }, hoje);
  const r = resumoVermes(linhas, hoje);
  const escolhidos = linhas.filter((l) => marcados.includes(l.animal_id));
  const prenhes = escolhidos.filter(
    (l) => String(l.situacao_reprodutiva ?? '').toUpperCase() === 'PRENHA'
  ).length;
  const matriz = palavraDoPapel('matriz', especieId);
  const matrizes = palavraDoPapel('matriz', especieId, true);

  const mudarFiltro = (f: FiltroVermes) => {
    setFiltro(f);
    setPagina(1);
  };

  const exportar = (formato: FormatoExportacao) => {
    const dados = vistas.map((l) => ({
      Brinco: l.brinco,
      Categoria: l.categoria ?? '',
      Lote: l.lote ?? 'Sem lote',
      Nota: l.nota ?? '',
      'Ovos por grama': l.opg ?? '',
      'Avaliado em': l.data_avaliacao ? formatDateBR(l.data_avaliacao) : '',
      'Nota anterior': l.nota_anterior ?? '',
      'Notas 3 a 5 em 6 meses': l.notas_altas_6m,
      'Vermífugos em 6 meses': l.doses_6m,
      'Último vermífugo': l.ultima_dose ? formatDateBR(l.ultima_dose) : '',
      Situação: situacao(l).texto,
    }));
    if (formato === 'csv') {
      exportToCSV(dados, 'vermes_e_anemia');
    } else if (formato === 'excel') {
      void exportToExcel(dados, 'vermes_e_anemia');
    } else {
      void exportToPDF(dados, 'vermes_e_anemia', 'Vermes e anemia');
    }
  };

  const abrirVermifugo = () => {
    if (escolhidos.length > MAXIMO_POR_MANEJO) {
      toast.error(`São até ${MAXIMO_POR_MANEJO} animais por vez. Marque menos animais.`);
      return;
    }
    setVermifugando(true);
  };

  return (
    <>
      <div className="next-gen-kpi-grid">
        {isLoading ? (
          Array.from({ length: 4 }, (_, i) => <KPISkeleton key={i} />)
        ) : (
          <>
            <TauzeStatCard
              label="Para vermifugar"
              value={String(r.tratar)}
              subtitle="Nota 3, 4 ou 5 sem dose depois"
              icon={Syringe}
              color="hsl(var(--brand))"
              onClick={() => mudarFiltro('tratar')}
              clickHint="Mostrar só quem precisa de vermífugo"
            />
            <TauzeStatCard
              label="Avaliados"
              value={`${r.avaliados} de ${r.total}`}
              subtitle={`Nos últimos ${DIAS_AVALIACAO_VALE} dias`}
              icon={Eye}
              color="hsl(var(--brand))"
              onClick={() => mudarFiltro('sem_avaliacao')}
              clickHint="Mostrar quem falta avaliar"
            />
            <TauzeStatCard
              label="Sem precisar de dose"
              value={String(r.poupados)}
              subtitle="Nota 1 ou 2 na última avaliação"
              icon={HeartPulse}
              color="hsl(var(--brand))"
            />
            <TauzeStatCard
              label="Avaliar descarte"
              value={String(r.descarte)}
              subtitle="3 notas altas ou 8 doses em 6 meses"
              icon={AlertTriangle}
              color="hsl(var(--brand))"
              onClick={() => mudarFiltro('descarte')}
              clickHint="Mostrar quem repete nota alta"
            />
          </>
        )}
      </div>

      <div className="tauze-controls-row">
        {abas}
        <div className="tauze-search-wrapper">
          <Search size={18} className="s-icon" />
          <input
            type="text"
            className="tauze-search-input"
            placeholder="Buscar brinco ou nome..."
            value={busca}
            onChange={(e) => {
              setBusca(e.target.value);
              setPagina(1);
            }}
          />
        </div>
        <label className="barra-campo">
          Mostrar
          <select
            className="tauze-input"
            value={filtro}
            onChange={(e) => mudarFiltro(e.target.value as FiltroVermes)}
          >
            <option value="todos">Todos</option>
            <option value="tratar">Para vermifugar</option>
            <option value="sem_avaliacao">Falta avaliar</option>
            <option value="descarte">Avaliar descarte</option>
          </select>
        </label>
        <label className="barra-campo">
          Lote
          <select
            className="tauze-input"
            value={loteId}
            onChange={(e) => {
              setLoteId(e.target.value);
              setPagina(1);
            }}
          >
            <option value="">Todos</option>
            {lotes.map(([id, nome]) => (
              <option key={id} value={id}>
                {nome}
              </option>
            ))}
          </select>
        </label>
        <div className="tauze-filter-group">
          <BotaoExportar aoExportar={exportar} desabilitado={vistas.length === 0} />
        </div>
      </div>

      <div className="management-content">
        <ModernTable
          mobileCards
          hideHeader
          loading={isLoading}
          data={vistas
            .slice((pagina - 1) * 20, pagina * 20)
            .map((l) => ({ ...l, id: l.animal_id }))}
          totalCount={vistas.length}
          currentPage={pagina}
          onPageChange={setPagina}
          itemsPerPage={20}
          selectable={podeEscrever}
          selectedItems={marcados}
          onSelectionChange={(ids) => setMarcados(ids.map(String))}
          emptyState={
            error ? (
              <FalhaAoCarregar oQue="o controle de vermes" aoTentar={refetch} />
            ) : (
              <EmptyState
                title={
                  !fazendaId
                    ? 'Escolha uma fazenda'
                    : linhas.length === 0
                      ? 'Nenhum animal desta criação'
                      : 'Nenhum animal neste filtro'
                }
                description={
                  !fazendaId
                    ? 'O controle de vermes é feito por fazenda. Escolha a sua no menu.'
                    : linhas.length === 0
                      ? 'Cadastre os animais para começar a avaliar.'
                      : 'Mude o filtro para ver os outros animais.'
                }
                icon={ClipboardCheck}
              />
            )
          }
          columns={[
            {
              header: 'Animal',
              accessor: (l) => (
                <div>
                  <strong>{l.brinco}</strong>
                  <div style={{ fontSize: 12, color: 'hsl(var(--text-muted))' }}>
                    {l.categoria ?? '—'}
                  </div>
                </div>
              ),
            },
            { header: 'Lote', accessor: (l) => l.lote ?? 'Sem lote' },
            { header: 'Nota', accessor: (l) => <Nota nota={l.nota} />, align: 'center' },
            {
              header: 'Avaliado em',
              accessor: (l) =>
                l.data_avaliacao ? (
                  <div>
                    {formatDateBR(l.data_avaliacao)}
                    {l.opg != null && (
                      <div style={{ fontSize: 12, color: 'hsl(var(--text-muted))' }}>
                        {quantia(l.opg)} ovos/g
                      </div>
                    )}
                  </div>
                ) : (
                  '—'
                ),
              align: 'center',
            },
            {
              header: 'Anterior',
              accessor: (l) => <Nota nota={l.nota_anterior} />,
              align: 'center',
            },
            { header: 'Notas 3 a 5', accessor: (l) => String(l.notas_altas_6m), align: 'center' },
            { header: 'Doses', accessor: (l) => String(l.doses_6m), align: 'center' },
            {
              header: 'Última dose',
              accessor: (l) => (l.ultima_dose ? formatDateBR(l.ultima_dose) : '—'),
              align: 'center',
            },
            {
              header: 'Situação',
              accessor: (l) => {
                const s = situacao(l);
                return <span className={`status-pill ${s.classe}`}>{s.texto}</span>;
              },
              align: 'center',
            },
          ]}
        />
        <p className="aviso-da-tela">
          Notas 3 a 5 e doses contam os últimos 6 meses. A nota de anemia serve para o verme que
          suga sangue; para os outros, peça o exame de fezes ao veterinário.
        </p>
      </div>

      {podeEscrever && escolhidos.length > 0 && (
        <div className="barra-selecao" data-testid="barra-selecao">
          <div className="barra-selecao-grupo">
            <span>{quantos(escolhidos.length, 'animal marcado', 'animais marcados')}.</span>
            {vistas.some((l) => !marcados.includes(l.animal_id)) && (
              <button
                type="button"
                className="barra-selecao-link"
                onClick={() => setMarcados(vistas.map((l) => l.animal_id))}
              >
                Marcar todos do filtro ({vistas.length})
              </button>
            )}
            <button type="button" className="barra-selecao-link" onClick={() => setMarcados([])}>
              Limpar
            </button>
          </div>
          {prenhes > 0 && (
            <div className="barra-selecao-grupo">
              {quantos(prenhes, `${matriz} prenhe`, `${matrizes} prenhes`)}: confira na bula se o
              produto serve.
            </div>
          )}
          <div className="barra-selecao-grupo">
            <button type="button" className="primary-btn" onClick={abrirVermifugo}>
              <Syringe size={14} /> Vermifugar ({escolhidos.length})
            </button>
            <button
              type="button"
              className="glass-btn secondary"
              aria-label="Desmarcar os animais"
              onClick={() => setMarcados([])}
            >
              <X size={14} /> Fechar
            </button>
          </div>
        </div>
      )}

      {avaliando && fazendaId && (
        <AvaliarVermesModal
          fazendaId={fazendaId}
          especieId={especieId}
          linhas={linhas}
          lotes={lotes}
          loteInicial={loteId}
          onFechar={() => onAvaliar(false)}
          onGravado={(paraTratar) => {
            // Quem precisa de dose já fica marcado: falta só escolher o produto.
            setMarcados(paraTratar);
            setLoteId('');
            setBusca('');
            mudarFiltro(paraTratar.length > 0 ? 'tratar' : 'todos');
            void qc.invalidateQueries({ queryKey: chave });
          }}
        />
      )}

      {vermifugando && (
        <QuickManejoModal
          isOpen
          onClose={() => setVermifugando(false)}
          animals={escolhidos.map((l) => ({
            id: l.animal_id,
            brinco: l.brinco,
            peso_atual: l.peso_atual,
            especie_id: especieId,
            fazenda_id: fazendaId,
            status: 'ATIVO',
          }))}
          activeTenantId={tenantId}
          activeFarmId={fazendaId ?? ''}
          insertPayload={insertPayload}
          manejoInicial={{ tipo: 'vermifugo', titulo: 'Vermífugo', via: 'ORAL' }}
          onSuccess={() => {
            setMarcados([]);
            void qc.invalidateQueries({ queryKey: chave });
          }}
        />
      )}
    </>
  );
};
