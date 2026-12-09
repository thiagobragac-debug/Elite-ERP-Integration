import React, { useMemo, useState } from 'react';
import { CalendarRange, Pencil, Plus, Trash2 } from 'lucide-react';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { supabase } from '../../../lib/supabase';
import { useFarmFilter } from '../../../hooks/useFarmFilter';
import { usePermissions } from '../../../hooks/usePermissions';
import { useConfirm } from '../../../contexts/ConfirmContext';
import { usePersistentState } from '../../../hooks/usePersistentState';
import {
  DIAS_TOQUE_APOS_FIM_ESTACAO,
  indicadoresEstacao,
  type EventoCobertura,
} from '../../../utils/reproducao';
import { fetchAllRows } from '../../../utils/supabasePaging';
import { addDaysISO } from '../../../utils/zootecnia';
import { formatDateBR } from '../../../utils/date';

interface Estacao {
  id: string;
  nome: string;
  data_inicio: string;
  data_fim: string;
  meta_prenhez_pct: number | null;
  observacoes: string | null;
}

const FORM_VAZIO = { nome: '', data_inicio: '', data_fim: '', meta: '', observacoes: '' };

const SITUACAO_ROTULO = {
  FUTURA: 'Ainda não começou',
  EM_ANDAMENTO: 'Em andamento',
  ENCERRADA: 'Encerrada',
} as const;

const pct = (v: number | null) =>
  v === null ? '—' : `${v.toLocaleString('pt-BR', { maximumFractionDigits: 1 })}%`;

/** Estações de monta: janela de datas em que as matrizes são expostas ao touro/IATF e seus indicadores. */
export const EstacaoMontaPanel: React.FC = () => {
  const { can } = usePermissions();
  const { confirm } = useConfirm();
  const queryClient = useQueryClient();
  const { activeTenantId, activeFarmId, isGlobalMode, applyFarmFilter, canCreate, insertPayload } =
    useFarmFilter();
  const podeEscrever = can('bovinocultura_reproducao', 'write') && canCreate;
  const podeExcluir = can('bovinocultura_reproducao', 'delete') && canCreate;

  const [escolhidaId, setEscolhidaId] = usePersistentState<string>('EstacaoMonta_escolhida', '');
  const [painelAberto, setPainelAberto] = useState(false);
  const [editandoId, setEditandoId] = useState<string | null>(null);
  const [form, setForm] = useState(FORM_VAZIO);

  const chaveEstacoes = ['estacoes_monta', activeTenantId, activeFarmId, isGlobalMode];
  const { data: estacoes = [], isLoading } = useQuery<Estacao[]>({
    queryKey: chaveEstacoes,
    enabled: !!activeTenantId,
    queryFn: async () => {
      const { data, error } = await applyFarmFilter(
        supabase
          .from('estacoes_monta')
          .select('id, nome, data_inicio, data_fim, meta_prenhez_pct, observacoes')
          .is('deleted_at', null)
          .order('data_inicio', { ascending: false })
      );
      if (error) {
        throw error;
      }
      return (data ?? []) as Estacao[];
    },
  });

  const estacao = useMemo(
    () => estacoes.find((e) => e.id === escolhidaId) ?? estacoes[0] ?? null,
    [estacoes, escolhidaId]
  );

  // Eventos da janela da estação e dos toques até 150 dias depois do fim. Em blocos de 1.000
  // (o PostgREST corta a resposta nesse número sem avisar) e com teto de data, para que o toque
  // de uma estação seguinte não entre na conta de uma estação encerrada.
  const { data: eventos = [], isLoading: carregandoEventos } = useQuery<EventoCobertura[]>({
    queryKey: [
      'estacao_monta_eventos',
      activeTenantId,
      activeFarmId,
      isGlobalMode,
      estacao?.id,
      estacao?.data_inicio,
      estacao?.data_fim,
    ],
    enabled: !!activeTenantId && !!estacao,
    queryFn: async () => {
      const limite =
        addDaysISO(estacao!.data_fim, DIAS_TOQUE_APOS_FIM_ESTACAO) ?? estacao!.data_fim;
      return fetchAllRows<EventoCobertura>((de, ate) =>
        applyFarmFilter(
          supabase
            .from('eventos_reprodutivos')
            .select(
              'animal_id, tipo_evento, resultado, data_evento, status, dias_gestacao, data_cobertura'
            )
            .is('deleted_at', null)
            .in('tipo_evento', ['IATF', 'Monta', 'Palpação'])
            .gte('data_evento', estacao!.data_inicio)
            .lte('data_evento', limite)
            .order('data_evento', { ascending: true })
            .order('id', { ascending: true })
            .range(de, ate)
        )
      );
    },
  });

  const ind = useMemo(
    () => (estacao ? indicadoresEstacao(eventos, estacao, new Date()) : null),
    [estacao, eventos]
  );

  const abrirNova = () => {
    setEditandoId(null);
    setForm(FORM_VAZIO);
    setPainelAberto(true);
  };
  const abrirEdicao = (e: Estacao) => {
    setEditandoId(e.id);
    setForm({
      nome: e.nome,
      data_inicio: e.data_inicio,
      data_fim: e.data_fim,
      meta: e.meta_prenhez_pct === null ? '' : String(e.meta_prenhez_pct),
      observacoes: e.observacoes ?? '',
    });
    setPainelAberto(true);
  };

  const salvar = useMutation({
    mutationFn: async () => {
      const nome = form.nome.trim();
      if (!nome) {
        throw new Error('Informe o nome da estação (ex.: Estação 2026/27).');
      }
      if (!form.data_inicio || !form.data_fim) {
        throw new Error('Informe o início e o fim da estação.');
      }
      if (form.data_fim < form.data_inicio) {
        throw new Error('O fim da estação não pode ser anterior ao início.');
      }
      const meta = form.meta.trim() === '' ? null : parseFloat(form.meta.replace(',', '.'));
      if (meta !== null && (!Number.isFinite(meta) || meta < 0 || meta > 100)) {
        throw new Error('A meta de prenhez deve ficar entre 0 e 100%.');
      }
      const campos = {
        nome,
        data_inicio: form.data_inicio,
        data_fim: form.data_fim,
        meta_prenhez_pct: meta,
        observacoes: form.observacoes.trim() || null,
      };
      if (editandoId) {
        const { error } = await supabase
          .from('estacoes_monta')
          .update(campos)
          .eq('id', editandoId)
          .eq('tenant_id', activeTenantId as string);
        if (error) {
          throw error;
        }
        return editandoId;
      }
      const { data, error } = await supabase
        .from('estacoes_monta')
        .insert([{ ...insertPayload, ...campos }])
        .select('id')
        .single();
      if (error) {
        throw error;
      }
      return data.id as string;
    },
    onSuccess: (id) => {
      toast.success(editandoId ? 'Estação atualizada.' : 'Estação criada.');
      setEscolhidaId(id);
      setPainelAberto(false);
      queryClient.invalidateQueries({ queryKey: ['estacoes_monta'] });
    },
    onError: (e: any) => {
      toast.error(
        e?.code === '23505'
          ? 'Já existe uma estação com esse nome nesta fazenda.'
          : (e?.message ?? 'Não foi possível salvar a estação.')
      );
    },
  });

  const excluir = async (e: Estacao) => {
    const ok = await confirm({
      title: 'Excluir estação de monta',
      description: `Excluir "${e.nome}"? Os eventos reprodutivos (coberturas e toques) não são apagados; só a estação deixa de existir.`,
      confirmText: 'Excluir',
      cancelText: 'Cancelar',
      variant: 'danger',
    });
    if (!ok) {
      return;
    }
    const { error } = await supabase
      .from('estacoes_monta')
      .update({ deleted_at: new Date().toISOString() })
      .eq('id', e.id)
      .eq('tenant_id', activeTenantId as string);
    if (error) {
      toast.error(error.message);
      return;
    }
    toast.success('Estação excluída.');
    setEscolhidaId('');
    queryClient.invalidateQueries({ queryKey: ['estacoes_monta'] });
  };

  const cartao = (rotulo: string, valor: string, dica?: string, destaque?: boolean) => (
    <div
      key={rotulo}
      title={dica}
      style={{
        flex: '1 1 130px',
        minWidth: 120,
        padding: '10px 14px',
        borderRadius: 12,
        border: '1px solid hsl(var(--border))',
        background: 'hsl(var(--bg-card))',
      }}
    >
      <div
        style={{
          fontSize: 10,
          fontWeight: 700,
          textTransform: 'uppercase',
          color: 'hsl(var(--text-muted))',
        }}
      >
        {rotulo}
      </div>
      <div
        style={{
          fontSize: 20,
          fontWeight: 800,
          color: destaque ? 'hsl(var(--brand))' : 'hsl(var(--text-main))',
        }}
      >
        {valor}
      </div>
    </div>
  );

  return (
    <section
      aria-label="Estação de monta"
      style={{
        display: 'flex',
        flexDirection: 'column',
        gap: 12,
        padding: 16,
        marginBottom: 16,
        borderRadius: 16,
        border: '1px solid hsl(var(--border))',
        background: 'hsl(var(--bg-card))',
      }}
    >
      <div style={{ display: 'flex', alignItems: 'center', gap: 10, flexWrap: 'wrap' }}>
        <CalendarRange size={18} style={{ color: 'hsl(var(--brand))' }} />
        <strong style={{ fontSize: 14 }}>Estação de monta</strong>
        {estacoes.length > 0 && (
          <select
            className="tauze-input"
            style={{ width: 'auto', minWidth: 200 }}
            aria-label="Estação de monta selecionada"
            value={estacao?.id ?? ''}
            onChange={(e) => setEscolhidaId(e.target.value)}
          >
            {estacoes.map((e) => (
              <option key={e.id} value={e.id}>
                {e.nome}
              </option>
            ))}
          </select>
        )}
        <div style={{ flex: 1 }} />
        {estacao && podeEscrever && (
          <button
            type="button"
            className="secondary-btn"
            onClick={() => abrirEdicao(estacao)}
            title="Editar estação"
          >
            <Pencil size={14} /> Editar
          </button>
        )}
        {estacao && podeExcluir && (
          <button
            type="button"
            className="secondary-btn"
            onClick={() => excluir(estacao)}
            title="Excluir estação"
          >
            <Trash2 size={14} /> Excluir
          </button>
        )}
        {podeEscrever && (
          <button type="button" className="primary-btn" onClick={abrirNova}>
            <Plus size={14} /> Nova estação
          </button>
        )}
      </div>

      {isLoading ? (
        <p style={{ margin: 0, fontSize: 13, color: 'hsl(var(--text-muted))' }}>Carregando…</p>
      ) : !estacao ? (
        <p style={{ margin: 0, fontSize: 13, color: 'hsl(var(--text-muted))' }}>
          {isGlobalMode
            ? 'Selecione uma fazenda para ver ou criar estações de monta.'
            : 'Nenhuma estação cadastrada. Crie uma para acompanhar as matrizes expostas e a taxa de prenhez do período.'}
        </p>
      ) : (
        <>
          <div style={{ fontSize: 13, color: 'hsl(var(--text-muted))' }}>
            {formatDateBR(estacao.data_inicio)} a {formatDateBR(estacao.data_fim)} ·{' '}
            <strong>{ind ? SITUACAO_ROTULO[ind.situacao] : '—'}</strong>
            {estacao.meta_prenhez_pct !== null && (
              <> · Meta de prenhez {pct(estacao.meta_prenhez_pct)}</>
            )}
          </div>
          {carregandoEventos || !ind ? (
            <p style={{ margin: 0, fontSize: 13, color: 'hsl(var(--text-muted))' }}>
              Calculando indicadores…
            </p>
          ) : (
            <div style={{ display: 'flex', gap: 10, flexWrap: 'wrap' }}>
              {cartao(
                'Matrizes expostas',
                String(ind.expostas),
                'Cobertas por IATF ou monta dentro da estação'
              )}
              {cartao('Prenhas', String(ind.prenhas))}
              {cartao(
                'Taxa de prenhez',
                pct(ind.taxaPrenhezPct),
                'Prenhas ÷ (expostas − as que ainda estão no prazo do toque)',
                true
              )}
              {cartao('Vazias', String(ind.vazias))}
              {cartao(
                'Aguardando toque',
                String(ind.aguardandoDiagnostico),
                'Cobertas há menos de 30 dias'
              )}
              {cartao(
                'Sem toque lançado',
                String(ind.semDiagnostico),
                'Cobertas há mais de 30 dias e sem diagnóstico: lance o toque'
              )}
              {cartao(
                'IATF',
                `${ind.iatf.prenhas}/${ind.iatf.expostas}`,
                'Prenhas / expostas por IATF'
              )}
              {cartao(
                'Monta natural',
                `${ind.monta.prenhas}/${ind.monta.expostas}`,
                'Prenhas / expostas por monta natural'
              )}
            </div>
          )}
          {ind &&
            estacao.meta_prenhez_pct !== null &&
            ind.taxaPrenhezPct !== null &&
            ind.taxaPrenhezPct < estacao.meta_prenhez_pct && (
              <div style={{ fontSize: 12, color: '#f59e0b' }}>
                Taxa abaixo da meta de {pct(estacao.meta_prenhez_pct)}.
              </div>
            )}
          {estacao.observacoes && (
            <div style={{ fontSize: 12, color: 'hsl(var(--text-muted))' }}>
              {estacao.observacoes}
            </div>
          )}
        </>
      )}

      <SidePanel
        isOpen={painelAberto}
        onClose={() => setPainelAberto(false)}
        onSubmit={(e) => {
          e.preventDefault();
          salvar.mutate();
        }}
        title={editandoId ? 'Editar estação de monta' : 'Nova estação de monta'}
        subtitle="Período em que as matrizes são expostas ao touro ou à IATF."
        icon={CalendarRange}
        submitLabel={editandoId ? 'Salvar alterações' : 'Criar estação'}
        loading={salvar.isPending}
      >
        <div style={{ gridColumn: 'span 4', display: 'flex', flexDirection: 'column', gap: 16 }}>
          <div className="tauze-field-group">
            <label className="tauze-label" htmlFor="estacao-nome">
              Nome <span style={{ color: '#ef4444' }}>*</span>
            </label>
            <input
              id="estacao-nome"
              className="tauze-input"
              placeholder="Ex.: Estação 2026/27"
              value={form.nome}
              onChange={(e) => setForm({ ...form, nome: e.target.value })}
            />
          </div>
          <div style={{ display: 'flex', gap: 12, flexWrap: 'wrap' }}>
            <div className="tauze-field-group" style={{ flex: '1 1 160px' }}>
              <label className="tauze-label" htmlFor="estacao-inicio">
                Início <span style={{ color: '#ef4444' }}>*</span>
              </label>
              <input
                id="estacao-inicio"
                className="tauze-input"
                type="date"
                value={form.data_inicio}
                onChange={(e) => setForm({ ...form, data_inicio: e.target.value })}
              />
            </div>
            <div className="tauze-field-group" style={{ flex: '1 1 160px' }}>
              <label className="tauze-label" htmlFor="estacao-fim">
                Fim <span style={{ color: '#ef4444' }}>*</span>
              </label>
              <input
                id="estacao-fim"
                className="tauze-input"
                type="date"
                value={form.data_fim}
                min={form.data_inicio || undefined}
                onChange={(e) => setForm({ ...form, data_fim: e.target.value })}
              />
            </div>
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label" htmlFor="estacao-meta">
              Meta de prenhez (%) <span style={{ fontWeight: 400 }}>(opcional)</span>
            </label>
            <input
              id="estacao-meta"
              className="tauze-input"
              inputMode="decimal"
              placeholder="Ex.: 80"
              value={form.meta}
              onChange={(e) => setForm({ ...form, meta: e.target.value })}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label" htmlFor="estacao-obs">
              Observações
            </label>
            <textarea
              id="estacao-obs"
              className="tauze-input tauze-textarea"
              value={form.observacoes}
              onChange={(e) => setForm({ ...form, observacoes: e.target.value })}
              style={{ minHeight: 72, resize: 'vertical' }}
            />
          </div>
        </div>
      </SidePanel>
    </section>
  );
};
