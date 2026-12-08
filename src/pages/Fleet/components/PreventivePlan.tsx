import React, { useMemo, useState } from 'react';
import toast from 'react-hot-toast';
import {
  CalendarClock,
  ClipboardList,
  Edit3,
  Pause,
  Play,
  Plus,
  Search,
  Trash2,
  Wrench,
  Check,
} from 'lucide-react';
import { ModernTable } from '../../../components/DataTable/ModernTable';
import { EmptyState } from '../../../components/Feedback/EmptyState';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { SearchableSelect } from '../../../components/Forms/SearchableSelect';
import { useConfirm } from '../../../contexts/ConfirmContext';
import { formatDateBR } from '../../../utils/date';
import {
  PLANO_PADRAO,
  SITUACAO_PLANO,
  descreveIntervalo,
  descreveProxima,
  formatarMedidor,
  usaKm,
  type ItemPlano,
  type SituacaoPlano,
} from '../../../utils/manutencaoFrota';
import { usePreventivePlan } from '../hooks/usePreventivePlan';
import { PlanItemForm } from './PlanItemForm';

const ORDEM: Record<SituacaoPlano, number> = { VENCIDA: 0, PROXIMA: 1, EM_DIA: 2 };
type Filtro = 'TODAS' | SituacaoPlano;

interface PreventivePlanProps {
  /** leva o usuário ao quadro de OS (usado depois de abrir a OS de um item) */
  onVerOrdens: () => void;
  podeEscrever?: boolean;
  podeExcluir?: boolean;
}

/**
 * Plano de manutenção preventiva: os serviços periódicos de cada máquina, quanto falta para
 * cada um e a ação seguinte (abrir a OS). A situação é calculada no servidor a partir do
 * medidor atual da máquina e da data.
 */
export const PreventivePlan: React.FC<PreventivePlanProps> = ({
  onVerOrdens,
  podeEscrever = true,
  podeExcluir = true,
}) => {
  const {
    itens,
    maquinas,
    loading,
    saveItem,
    isSaving,
    togglePause,
    deleteItem,
    openOrder,
    isOpeningOrder,
    applyTemplate,
    isApplyingTemplate,
  } = usePreventivePlan();
  const { confirm } = useConfirm();

  const [busca, setBusca] = useState('');
  const [filtro, setFiltro] = useState<Filtro>('TODAS');
  const [formAberto, setFormAberto] = useState(false);
  const [emEdicao, setEmEdicao] = useState<ItemPlano | null>(null);
  const [chaveForm, setChaveForm] = useState(0);
  const [padraoAberto, setPadraoAberto] = useState(false);
  const [maquinaPadrao, setMaquinaPadrao] = useState('');

  // máquina baixada e item pausado não entram na contagem de avisos
  const vivos = useMemo(() => itens.filter((i) => i.maquina_status !== 'inactive'), [itens]);
  const contagem = useMemo(() => {
    const c = { VENCIDA: 0, PROXIMA: 0, EM_DIA: 0 } as Record<SituacaoPlano, number>;
    vivos.filter((i) => i.ativo).forEach((i) => (c[i.situacao] += 1));
    return c;
  }, [vivos]);

  const linhas = useMemo(() => {
    const termo = busca.trim().toLowerCase();
    return vivos
      .filter((i) => filtro === 'TODAS' || (i.ativo && i.situacao === filtro))
      .filter(
        (i) =>
          !termo ||
          i.maquina_nome.toLowerCase().includes(termo) ||
          i.descricao.toLowerCase().includes(termo)
      )
      .sort(
        (a, b) =>
          Number(b.ativo) - Number(a.ativo) ||
          ORDEM[a.situacao] - ORDEM[b.situacao] ||
          a.maquina_nome.localeCompare(b.maquina_nome) ||
          Number(b.revisao_base) - Number(a.revisao_base) ||
          a.descricao.localeCompare(b.descricao)
      );
  }, [vivos, filtro, busca]);

  const abrirNovo = () => {
    setEmEdicao(null);
    setChaveForm((n) => n + 1);
    setFormAberto(true);
  };
  const abrirEdicao = (i: ItemPlano) => {
    setEmEdicao(i);
    setChaveForm((n) => n + 1);
    setFormAberto(true);
  };

  const excluir = async (i: ItemPlano) => {
    const ok = await confirm({
      title: 'Retirar serviço do plano',
      description: `"${i.descricao}" deixa de ser acompanhado em ${i.maquina_nome}. As ordens de serviço já feitas continuam no histórico.`,
      confirmText: 'Retirar',
      cancelText: 'Voltar',
      variant: 'danger',
    });
    if (ok) {
      deleteItem(i.id);
    }
  };

  const maqPadrao = maquinas.find((m: any) => m.id === maquinaPadrao);
  const servicosPadrao = maqPadrao ? PLANO_PADRAO[usaKm(maqPadrao.tipo_medidor) ? 'km' : 'h'] : [];
  const jaTem = new Set(
    itens.filter((i) => i.maquina_id === maquinaPadrao).map((i) => i.descricao.trim().toLowerCase())
  );

  const chips: { id: Filtro; rotulo: string; n: number; cor: string }[] = [
    { id: 'TODAS', rotulo: 'Todos', n: vivos.length, cor: 'hsl(var(--text-muted))' },
    { id: 'VENCIDA', rotulo: 'Vencidas', n: contagem.VENCIDA, cor: SITUACAO_PLANO.VENCIDA.cor },
    {
      id: 'PROXIMA',
      rotulo: 'Vencem em breve',
      n: contagem.PROXIMA,
      cor: SITUACAO_PLANO.PROXIMA.cor,
    },
    { id: 'EM_DIA', rotulo: 'Em dia', n: contagem.EM_DIA, cor: SITUACAO_PLANO.EM_DIA.cor },
  ];

  return (
    <div className="preventive-plan">
      <div
        style={{
          display: 'flex',
          flexWrap: 'wrap',
          alignItems: 'center',
          gap: '12px',
          marginBottom: '16px',
        }}
      >
        <div style={{ display: 'flex', gap: '8px', flexWrap: 'wrap' }}>
          {chips.map((c) => (
            <button
              key={c.id}
              type="button"
              onClick={() => setFiltro(c.id)}
              style={{
                display: 'inline-flex',
                alignItems: 'center',
                gap: '8px',
                padding: '6px 12px',
                borderRadius: '20px',
                border: `1px solid ${filtro === c.id ? c.cor : 'hsl(var(--border))'}`,
                background: filtro === c.id ? 'hsl(var(--bg-card))' : 'transparent',
                color: 'hsl(var(--text-main))',
                fontSize: '12px',
                fontWeight: 600,
                cursor: 'pointer',
              }}
            >
              {c.rotulo}
              <span style={{ fontWeight: 800, color: c.cor }}>{c.n}</span>
            </button>
          ))}
        </div>

        <div className="tauze-search-wrapper" style={{ flex: 1, minWidth: '220px' }}>
          <Search size={18} className="s-icon" />
          <input
            type="text"
            className="tauze-search-input"
            style={{ width: '100%' }}
            placeholder="Buscar por máquina ou serviço..."
            value={busca}
            onChange={(e) => setBusca(e.target.value)}
          />
        </div>

        {podeEscrever && (
          <>
            <button
              type="button"
              className="glass-btn secondary"
              onClick={() => {
                setMaquinaPadrao('');
                setPadraoAberto(true);
              }}
            >
              <ClipboardList size={16} /> Plano padrão
            </button>
            <button type="button" className="primary-btn" onClick={abrirNovo}>
              <Plus size={16} /> Novo serviço
            </button>
          </>
        )}
      </div>

      <ModernTable
        data={linhas}
        loading={loading}
        hideHeader={true}
        emptyState={
          <EmptyState
            title={itens.length === 0 ? 'Nenhuma máquina com plano' : 'Nada neste filtro'}
            description={
              itens.length === 0
                ? 'Cadastre as máquinas em Máquinas & Equipamentos: cada uma já nasce com a revisão geral. Depois inclua aqui os demais serviços periódicos.'
                : 'Nenhum serviço do plano corresponde ao filtro ou à busca.'
            }
            icon={CalendarClock}
          />
        }
        columns={[
          {
            header: 'Máquina',
            accessor: (i: ItemPlano) => (
              <div
                style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}
              >
                <span className="main-text" style={{ fontWeight: 800 }}>
                  {i.maquina_nome}
                </span>
                <span className="sub-meta" style={{ fontSize: '10px', fontWeight: 600 }}>
                  {formatarMedidor(i.medidor_atual, i.usa_km ? 'km' : 'h')} atuais
                </span>
              </div>
            ),
            align: 'left' as const,
          },
          {
            header: 'Serviço',
            accessor: (i: ItemPlano) => (
              <div
                style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}
              >
                <span style={{ fontWeight: 700, fontSize: '13px' }}>{i.descricao}</span>
                <span className="sub-meta" style={{ fontSize: '11px' }}>
                  {descreveIntervalo(i)}
                </span>
              </div>
            ),
            align: 'left' as const,
          },
          {
            header: 'Última realização',
            accessor: (i: ItemPlano) => (
              <span className="sub-meta" style={{ fontSize: '12px' }}>
                {formatarMedidor(i.ultimo_medidor, i.usa_km ? 'km' : 'h')}
                {i.ultima_data ? ` · ${formatDateBR(i.ultima_data)}` : ''}
              </span>
            ),
            align: 'center' as const,
          },
          {
            header: 'Próxima',
            accessor: (i: ItemPlano) => (
              <span style={{ fontSize: '12px', fontWeight: 600 }}>{descreveProxima(i) || '—'}</span>
            ),
            align: 'center' as const,
          },
          {
            header: 'Situação',
            accessor: (i: ItemPlano) => {
              const s = SITUACAO_PLANO[i.situacao];
              return (
                <div
                  style={{
                    display: 'flex',
                    flexDirection: 'column',
                    alignItems: 'center',
                    gap: '4px',
                  }}
                >
                  {i.ativo ? (
                    <span
                      style={{
                        fontSize: '11px',
                        fontWeight: 700,
                        color: s.cor,
                        background: s.fundo,
                        padding: '4px 10px',
                        borderRadius: '20px',
                        whiteSpace: 'nowrap',
                      }}
                    >
                      {s.rotulo}
                    </span>
                  ) : (
                    <span className="sub-meta" style={{ fontSize: '11px', fontWeight: 700 }}>
                      Pausado
                    </span>
                  )}
                  {i.os_aberta_id && (
                    <button
                      type="button"
                      onClick={onVerOrdens}
                      style={{
                        border: 'none',
                        background: 'transparent',
                        color: 'hsl(var(--brand))',
                        fontSize: '11px',
                        fontWeight: 700,
                        cursor: 'pointer',
                        padding: 0,
                      }}
                    >
                      OS em andamento
                    </button>
                  )}
                </div>
              );
            },
            align: 'center' as const,
          },
        ]}
        actions={(i: ItemPlano) => (
          <div className="modern-actions">
            {podeEscrever && i.ativo && !i.os_aberta_id && (
              <button
                className="action-dot info"
                title="Abrir ordem de serviço preventiva"
                disabled={isOpeningOrder}
                onClick={() => openOrder(i.id)}
              >
                <Wrench size={18} />
              </button>
            )}
            {podeEscrever && (
              <button className="action-dot edit" title="Editar" onClick={() => abrirEdicao(i)}>
                <Edit3 size={18} />
              </button>
            )}
            {podeEscrever && (
              <button
                className="action-dot"
                title={i.ativo ? 'Pausar (sai dos avisos)' : 'Reativar'}
                onClick={() => togglePause({ id: i.id, ativo: !i.ativo })}
              >
                {i.ativo ? <Pause size={18} /> : <Play size={18} />}
              </button>
            )}
            {podeExcluir && !i.revisao_base && (
              <button
                className="action-dot delete"
                title="Retirar do plano"
                onClick={() => excluir(i)}
              >
                <Trash2 size={18} />
              </button>
            )}
          </div>
        )}
      />

      <PlanItemForm
        key={`item-${chaveForm}`}
        isOpen={formAberto}
        item={emEdicao}
        maquinas={maquinas}
        isSaving={isSaving}
        onClose={() => setFormAberto(false)}
        onSubmit={(d) => saveItem(d, { onSuccess: () => setFormAberto(false) })}
      />

      <SidePanel
        isOpen={padraoAberto}
        onClose={() => setPadraoAberto(false)}
        onSubmit={(e) => {
          e.preventDefault();
          if (!maquinaPadrao) {
            toast.error('Selecione a máquina.');
            return;
          }
          applyTemplate(maquinaPadrao, { onSuccess: () => setPadraoAberto(false) });
        }}
        title="Plano padrão"
        subtitle="Inclui de uma vez os serviços periódicos usuais de uma máquina."
        icon={ClipboardList}
        loading={isApplyingTemplate}
        submitLabel="Incluir serviços"
        iconSubmit={Check}
      >
        <section className="tauze-form-section" style={{ marginBottom: 0 }}>
          <div className="tauze-field-group">
            <label className="tauze-label">Máquina</label>
            <SearchableSelect
              value={maquinaPadrao}
              onChange={(v: any) => setMaquinaPadrao(v)}
              options={maquinas.map((m: any) => ({ value: m.id, label: m.nome }))}
              placeholder="Selecione a máquina..."
            />
          </div>

          {maqPadrao && (
            <div style={{ marginTop: '16px' }}>
              <p style={{ fontSize: '12px', color: 'hsl(var(--text-muted))', margin: '0 0 10px' }}>
                Intervalos usuais para começar. A contagem parte da leitura de hoje; depois ajuste
                cada item pelo manual do fabricante e pela data real da última troca.
              </p>
              <ul style={{ listStyle: 'none', padding: 0, margin: 0, display: 'grid', gap: '6px' }}>
                {servicosPadrao.map((s) => {
                  const existe = jaTem.has(s.descricao.toLowerCase());
                  return (
                    <li
                      key={s.descricao}
                      style={{
                        display: 'flex',
                        justifyContent: 'space-between',
                        gap: '12px',
                        padding: '8px 12px',
                        borderRadius: '8px',
                        border: '1px solid hsl(var(--border))',
                        fontSize: '13px',
                        opacity: existe ? 0.55 : 1,
                      }}
                    >
                      <span style={{ fontWeight: 600 }}>{s.descricao}</span>
                      <span className="sub-meta" style={{ fontSize: '12px', whiteSpace: 'nowrap' }}>
                        {existe
                          ? 'já está no plano'
                          : descreveIntervalo({
                              intervalo_medidor: s.intervalo_medidor ?? null,
                              intervalo_dias: s.intervalo_dias ?? null,
                              usa_km: usaKm(maqPadrao.tipo_medidor),
                            })}
                      </span>
                    </li>
                  );
                })}
              </ul>
            </div>
          )}
        </section>
      </SidePanel>
    </div>
  );
};
