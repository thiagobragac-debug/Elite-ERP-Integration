import { palavraDoPapel } from '../../../constants/especies';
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
import { resumoEstacao } from '../../../utils/estacaoMonta';
import { formatDateBR, getTodayStr } from '../../../utils/date';
import { EstacaoMatrizes } from './estacao/EstacaoMatrizes';
import { EstacaoTouros } from './estacao/EstacaoTouros';
import { EstacaoIndicadores } from './estacao/EstacaoIndicadores';
import { EstacaoCiclos } from './estacao/EstacaoCiclos';
import { gestacaoLimiteDaEstacao, pct, type Estacao, type FatosEstacao } from './estacao/tipos';
import './estacao/Estacao.css';

const FORM_VAZIO = {
  nome: '',
  data_inicio: '',
  data_fim: '',
  meta: '',
  metaDesmama: '',
  observacoes: '',
};

const ABAS = [
  { id: 'RESUMO', rotulo: 'Resumo' },
  { id: 'MATRIZES', rotulo: 'Matrizes' },
  { id: 'TOUROS', rotulo: 'Touros' },
  { id: 'INDICADORES', rotulo: 'Indicadores' },
] as const;
type Aba = (typeof ABAS)[number]['id'];

const lerMeta = (texto: string, nome: string): number | null => {
  const t = texto.trim().replace(',', '.');
  if (!t) {
    return null;
  }
  const n = Number(t);
  if (!Number.isFinite(n) || n < 0 || n > 100) {
    throw new Error(`A meta de ${nome} deve ficar entre 0 e 100%.`);
  }
  return n;
};

/** Estações de monta: matrizes expostas, touros e resultado da cobertura até a desmama. */
export const EstacaoMontaPanel: React.FC = () => {
  const { can } = usePermissions();
  const { confirm } = useConfirm();
  const queryClient = useQueryClient();
  const {
    activeTenantId,
    activeFarmId,
    isGlobalMode,
    applyFarmFilter,
    canCreate,
    insertPayload,
    especieId,
  } = useFarmFilter();
  const podeEscrever = can('bovinocultura_reproducao', 'write') && canCreate;
  const podeExcluir = can('bovinocultura_reproducao', 'delete') && canCreate;

  const [escolhidaId, setEscolhidaId] = usePersistentState<string>('EstacaoMonta_escolhida', '');
  const [aba, setAba] = usePersistentState<Aba>('EstacaoMonta_aba', 'RESUMO');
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
          .select(
            'id, fazenda_id, nome, data_inicio, data_fim, meta_prenhez_pct, meta_desmama_pct, observacoes'
          )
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

  // Uma linha por matriz exposta, montada no servidor (sem o corte de 1.000 linhas da API).
  const {
    data: fatos,
    isLoading: carregandoFatos,
    error: erroFatos,
  } = useQuery<FatosEstacao>({
    queryKey: ['estacao_monta_fatos', estacao?.id, estacao?.data_inicio, estacao?.data_fim],
    enabled: !!estacao,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('estacao_monta_fatos', {
        p_estacao_id: estacao!.id,
      });
      if (error) {
        throw error;
      }
      return data as FatosEstacao;
    },
  });
  const recarregar = () => queryClient.invalidateQueries({ queryKey: ['estacao_monta_fatos'] });

  const hoje = getTodayStr();
  const ind = useMemo(
    () =>
      estacao && fatos
        ? resumoEstacao(fatos.matrizes, estacao, hoje, gestacaoLimiteDaEstacao(especieId))
        : null,
    [estacao, fatos, hoje, especieId]
  );
  const situacao = !estacao
    ? ''
    : hoje < estacao.data_inicio
      ? 'Ainda não começou'
      : hoje <= estacao.data_fim
        ? 'Em andamento'
        : 'Encerrada';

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
      metaDesmama: e.meta_desmama_pct === null ? '' : String(e.meta_desmama_pct),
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
      const campos = {
        nome,
        data_inicio: form.data_inicio,
        data_fim: form.data_fim,
        meta_prenhez_pct: lerMeta(form.meta, 'prenhez'),
        meta_desmama_pct: lerMeta(form.metaDesmama, 'desmama'),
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
      recarregar();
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

  const machos = palavraDoPapel('reprodutor', especieId, true).replace(/^./, (l) =>
    l.toUpperCase()
  );
  const cartao = (rotulo: string, valor: string, conta?: string, destaque?: boolean) => (
    <div key={rotulo} className={`estacao-cartao ${destaque ? 'destaque' : ''}`}>
      <div className="rotulo">{rotulo}</div>
      <div className="valor">{valor}</div>
      {conta && <div className="conta">{conta}</div>}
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
      <div className="tauze-controls-row">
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
        <div className="barra-folga" />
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
            : `Nenhuma estação cadastrada. Crie uma e inclua os lotes postos com ${palavraDoPapel('reprodutor', especieId)} ou em IATF para acompanhar da prenhez à desmama.`}
        </p>
      ) : (
        <>
          <div style={{ fontSize: 13, color: 'hsl(var(--text-muted))' }}>
            {formatDateBR(estacao.data_inicio)} a {formatDateBR(estacao.data_fim)} ·{' '}
            <strong>{situacao}</strong>
            {estacao.meta_prenhez_pct !== null && (
              <> · Meta de prenhez {pct(estacao.meta_prenhez_pct)}</>
            )}
          </div>
          <div className="tauze-tab-group" style={{ alignSelf: 'flex-start', flexWrap: 'wrap' }}>
            {ABAS.map((a) => (
              <button
                key={a.id}
                type="button"
                className={`tauze-tab-item ${aba === a.id ? 'active' : ''}`}
                onClick={() => setAba(a.id)}
              >
                {a.id === 'TOUROS' ? machos : a.rotulo}
              </button>
            ))}
          </div>
          {erroFatos ? (
            <p className="estacao-aviso atencao">
              Não foi possível carregar as matrizes da estação: {(erroFatos as Error).message}
            </p>
          ) : carregandoFatos || !fatos || !ind ? (
            <p className="estacao-aviso">Carregando…</p>
          ) : aba === 'MATRIZES' ? (
            <EstacaoMatrizes
              key={estacao.id}
              estacao={estacao}
              fatos={fatos}
              podeEscrever={podeEscrever}
              aoMudar={recarregar}
            />
          ) : aba === 'TOUROS' ? (
            <EstacaoTouros
              key={estacao.id}
              estacao={estacao}
              fatos={fatos}
              podeEscrever={podeEscrever}
              aoMudar={recarregar}
            />
          ) : aba === 'INDICADORES' ? (
            <>
              <EstacaoIndicadores
                estacao={estacao}
                fatos={fatos}
                podeEscrever={podeEscrever}
                aoMudar={recarregar}
              />
              <EstacaoCiclos estacaoId={estacao.id} />
            </>
          ) : (
            <>
              <div className="estacao-cartoes">
                {cartao(
                  'Expostas',
                  String(ind.expostas),
                  ind.foraDoCalculo > 0 ? `${ind.foraDoCalculo} fora do cálculo` : undefined
                )}
                {cartao(
                  'Inseminadas',
                  String(ind.servico.num),
                  ind.servico.valor !== null ? `${pct(ind.servico.valor)} das expostas` : undefined
                )}
                {cartao(
                  'Prenhas',
                  String(ind.prenhas),
                  `${ind.prenhasIatf} de IATF · ${ind.prenhasTouro} de ${palavraDoPapel('reprodutor', especieId)}`
                )}
                {cartao(
                  'Taxa de prenhez',
                  pct(ind.prenhez.valor),
                  ind.semToque > 0 ? `parcial: ${ind.semToque} sem toque` : 'prenhas ÷ expostas',
                  true
                )}
                {ind.vazias > 0 && cartao('Vazias', String(ind.vazias), 'ainda expostas')}
                {cartao('Falhadas', String(ind.falhadas), 'candidatas a descarte')}
                {cartao(
                  machos,
                  String(new Set(fatos.touros.map((x) => x.animal_id ?? x.identificacao)).size),
                  'na estação'
                )}
              </div>
              {ind.expostas === 0 && (
                <p className="estacao-aviso">
                  Nenhuma matriz na estação ainda. Na aba Matrizes, inclua os lotes postos com
                  {palavraDoPapel('reprodutor', especieId)}.
                </p>
              )}
              {estacao.meta_prenhez_pct !== null &&
                ind.prenhez.valor !== null &&
                ind.semToque === 0 &&
                ind.prenhez.valor < estacao.meta_prenhez_pct && (
                  <p className="estacao-aviso atencao">
                    Taxa de prenhez abaixo da meta de {pct(estacao.meta_prenhez_pct)}.
                  </p>
                )}
            </>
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
        subtitle={`Período em que as matrizes são expostas ao ${palavraDoPapel('reprodutor', especieId)} ou à IATF.`}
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
          <div style={{ display: 'flex', gap: 12, flexWrap: 'wrap' }}>
            <div className="tauze-field-group" style={{ flex: '1 1 160px' }}>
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
            <div className="tauze-field-group" style={{ flex: '1 1 160px' }}>
              <label className="tauze-label" htmlFor="estacao-meta-desmama">
                Meta de desmama (%) <span style={{ fontWeight: 400 }}>(opcional)</span>
              </label>
              <input
                id="estacao-meta-desmama"
                className="tauze-input"
                inputMode="decimal"
                placeholder="Ex.: 70"
                value={form.metaDesmama}
                onChange={(e) => setForm({ ...form, metaDesmama: e.target.value })}
              />
            </div>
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
