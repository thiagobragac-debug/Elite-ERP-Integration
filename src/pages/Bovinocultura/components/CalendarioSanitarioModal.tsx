import React, { useCallback, useEffect, useState } from 'react';
import { CalendarCheck, Plus, Trash2 } from 'lucide-react';
import toast from 'react-hot-toast';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { supabase } from '../../../lib/supabase';
import { useFarmFilter } from '../../../hooks/useFarmFilter';
import { usePermissions } from '../../../hooks/usePermissions';
import { useConfirm } from '../../../contexts/ConfirmContext';
import { formatDateBR } from '../../../utils/date';

interface Item {
  id: string;
  nome: string;
  titulo_busca: string;
  categoria: string | null;
  sexo: 'M' | 'F' | null;
  idade_min_meses: number;
  idade_max_meses: number | null;
  intervalo_dias: number | null;
  obrigatoria: boolean;
}

interface Pendencia {
  item_id: string;
  item_nome: string;
  obrigatoria: boolean;
  animal_id: string;
  brinco: string | null;
  ultima_aplicacao: string | null;
  vencimento: string | null;
  situacao: 'NUNCA' | 'VENCIDA' | 'A_VENCER';
}

const SITUACAO: Record<Pendencia['situacao'], { rotulo: string; cor: string }> = {
  VENCIDA: { rotulo: 'Vencida', cor: 'hsl(var(--destructive))' },
  NUNCA: { rotulo: 'Sem registro', cor: 'hsl(var(--warning, 38 92% 50%))' },
  A_VENCER: { rotulo: 'A vencer', cor: 'hsl(var(--muted-foreground))' },
};

const VAZIO = {
  nome: '',
  titulo_busca: '',
  categoria: '',
  sexo: '' as '' | 'M' | 'F',
  idade_min_meses: '0',
  idade_max_meses: '',
  intervalo_dias: '',
  obrigatoria: false,
};

/** Calendário sanitário da fazenda: o veterinário cadastra o que vale; o sistema só avisa o que está atrasado. */
export const CalendarioSanitarioModal: React.FC<{
  isOpen: boolean;
  onClose: () => void;
  onChange?: () => void;
}> = ({ isOpen, onClose, onChange }) => {
  const { activeTenantId } = useFarmFilter();
  const { can } = usePermissions();
  const { confirm } = useConfirm();
  const canWrite = can('bovinocultura_sanidade', 'write');
  const canDelete = can('bovinocultura_sanidade', 'delete');
  const [itens, setItens] = useState<Item[]>([]);
  const [pendencias, setPendencias] = useState<Pendencia[]>([]);
  const [form, setForm] = useState(VAZIO);
  const [salvando, setSalvando] = useState(false);

  const carregar = useCallback(async () => {
    const db = supabase as any;
    const [it, pe] = await Promise.all([
      db.from('calendario_sanitario').select('*').order('nome'),
      db.rpc('sanidade_calendario_pendencias', { p_dias_aviso: 30 }),
    ]);
    if (it.error) {
      toast.error('Não foi possível carregar o calendário sanitário.');
    } else {
      setItens(it.data ?? []);
    }
    setPendencias(pe.error ? [] : (pe.data ?? []));
  }, []);

  useEffect(() => {
    if (isOpen) {
      // eslint-disable-next-line react-hooks/set-state-in-effect -- carrega o calendário ao abrir o painel
      void carregar();
    }
  }, [isOpen, carregar]);

  const adicionar = async () => {
    const min = Number(form.idade_min_meses || 0);
    const max = form.idade_max_meses === '' ? null : Number(form.idade_max_meses);
    const intervalo = form.intervalo_dias === '' ? null : Number(form.intervalo_dias);
    if (!form.nome.trim() || form.titulo_busca.trim().length < 2) {
      toast.error('Informe o nome e o texto que identifica o manejo (ex.: brucelose).');
      return;
    }
    if (max !== null && max < min) {
      toast.error('A idade máxima não pode ser menor que a mínima.');
      return;
    }
    if (intervalo !== null && (intervalo < 1 || intervalo > 3650)) {
      toast.error('O intervalo deve ficar entre 1 e 3650 dias.');
      return;
    }
    setSalvando(true);
    const { error } = await (supabase as any).from('calendario_sanitario').insert({
      tenant_id: activeTenantId,
      nome: form.nome.trim(),
      titulo_busca: form.titulo_busca.trim(),
      categoria: form.categoria.trim() || null,
      sexo: form.sexo || null,
      idade_min_meses: min,
      idade_max_meses: max,
      intervalo_dias: intervalo,
      obrigatoria: form.obrigatoria,
    });
    setSalvando(false);
    if (error) {
      toast.error(
        error.code === '23505'
          ? 'Já existe um item com esse nome.'
          : `Não foi possível salvar: ${error.message}`
      );
      return;
    }
    toast.success('Item adicionado ao calendário.');
    setForm(VAZIO);
    await carregar();
    onChange?.();
  };

  const remover = async (item: Item) => {
    const ok = await confirm({
      title: 'Remover item do calendário?',
      description: `"${item.nome}" deixa de gerar avisos. O histórico de manejos não é alterado.`,
      confirmText: 'Remover',
      cancelText: 'Cancelar',
      variant: 'danger',
    });
    if (!ok) {
      return;
    }
    const { error } = await (supabase as any)
      .from('calendario_sanitario')
      .delete()
      .eq('id', item.id);
    if (error) {
      toast.error(`Não foi possível remover: ${error.message}`);
      return;
    }
    await carregar();
    onChange?.();
  };

  const alvo = (i: Item) =>
    [
      i.categoria,
      i.sexo === 'F' ? 'fêmeas' : i.sexo === 'M' ? 'machos' : null,
      i.idade_min_meses > 0 || i.idade_max_meses !== null
        ? `${i.idade_min_meses}${i.idade_max_meses !== null ? ` a ${i.idade_max_meses}` : '+'} meses`
        : null,
    ]
      .filter(Boolean)
      .join(' · ') || 'Todo o rebanho ativo';

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      title="Calendário Sanitário"
      subtitle="Defina o que vale para a sua fazenda; o sistema avisa o que está atrasado"
      icon={CalendarCheck}
      hideSubmit
      size="760px"
    >
      <div style={{ gridColumn: 'span 4', display: 'flex', flexDirection: 'column', gap: 24 }}>
        <section>
          <h4 style={{ margin: '0 0 8px' }}>Pendências ({pendencias.length})</h4>
          {itens.length === 0 ? (
            <p style={{ color: 'hsl(var(--muted-foreground))', fontSize: 13 }}>
              Nenhum item cadastrado. O sistema não traz calendário oficial: a obrigatoriedade varia
              por estado. Cadastre abaixo as vacinas e manejos definidos pelo responsável técnico.
            </p>
          ) : pendencias.length === 0 ? (
            <p style={{ color: 'hsl(var(--muted-foreground))', fontSize: 13 }}>
              Nada atrasado nem a vencer nos próximos 30 dias.
            </p>
          ) : (
            <div style={{ maxHeight: 260, overflowY: 'auto', display: 'grid', gap: 6 }}>
              {pendencias.map((p) => (
                <div
                  key={`${p.item_id}-${p.animal_id}`}
                  style={{
                    display: 'flex',
                    justifyContent: 'space-between',
                    gap: 12,
                    fontSize: 13,
                  }}
                >
                  <span>
                    <strong>#{p.brinco ?? p.animal_id.slice(0, 6)}</strong> · {p.item_nome}
                    {p.obrigatoria ? ' (obrigatória)' : ''}
                  </span>
                  <span style={{ color: SITUACAO[p.situacao].cor, whiteSpace: 'nowrap' }}>
                    {SITUACAO[p.situacao].rotulo}
                    {p.vencimento ? ` · ${formatDateBR(p.vencimento)}` : ''}
                  </span>
                </div>
              ))}
            </div>
          )}
        </section>

        <section>
          <h4 style={{ margin: '0 0 8px' }}>Itens do calendário</h4>
          <div style={{ display: 'grid', gap: 6 }}>
            {itens.map((i) => (
              <div
                key={i.id}
                style={{
                  display: 'flex',
                  justifyContent: 'space-between',
                  alignItems: 'center',
                  gap: 12,
                  fontSize: 13,
                }}
              >
                <span>
                  <strong>{i.nome}</strong>
                  {i.obrigatoria ? ' · obrigatória' : ''}
                  <br />
                  <span style={{ color: 'hsl(var(--muted-foreground))' }}>
                    {alvo(i)} ·{' '}
                    {i.intervalo_dias ? `a cada ${i.intervalo_dias} dias` : 'dose única'} · manejo
                    com “{i.titulo_busca}” no título
                  </span>
                </span>
                {canDelete && (
                  <button
                    type="button"
                    className="glass-btn secondary"
                    aria-label={`Remover ${i.nome}`}
                    onClick={() => remover(i)}
                  >
                    <Trash2 size={14} />
                  </button>
                )}
              </div>
            ))}
          </div>
        </section>

        {canWrite && (
          <section>
            <h4 style={{ margin: '0 0 8px' }}>Novo item</h4>
            <div className="tauze-input-grid grid-col-2">
              <div className="tauze-field-group">
                <label className="tauze-label" htmlFor="cal-nome">
                  Nome
                </label>
                <input
                  id="cal-nome"
                  className="tauze-input"
                  value={form.nome}
                  placeholder="Ex.: Brucelose (bezerras)"
                  onChange={(e) => setForm({ ...form, nome: e.target.value })}
                />
              </div>
              <div className="tauze-field-group">
                <label className="tauze-label" htmlFor="cal-busca">
                  Texto do manejo
                </label>
                <input
                  id="cal-busca"
                  className="tauze-input"
                  value={form.titulo_busca}
                  placeholder="Ex.: brucelose"
                  onChange={(e) => setForm({ ...form, titulo_busca: e.target.value })}
                />
              </div>
              <div className="tauze-field-group">
                <label className="tauze-label" htmlFor="cal-cat">
                  Categoria (opcional)
                </label>
                <input
                  id="cal-cat"
                  className="tauze-input"
                  value={form.categoria}
                  placeholder="Ex.: Bezerro"
                  onChange={(e) => setForm({ ...form, categoria: e.target.value })}
                />
              </div>
              <div className="tauze-field-group">
                <label className="tauze-label" htmlFor="cal-sexo">
                  Sexo
                </label>
                <select
                  id="cal-sexo"
                  className="tauze-input"
                  value={form.sexo}
                  onChange={(e) => setForm({ ...form, sexo: e.target.value as '' | 'M' | 'F' })}
                >
                  <option value="">Todos</option>
                  <option value="F">Fêmeas</option>
                  <option value="M">Machos</option>
                </select>
              </div>
              <div className="tauze-field-group">
                <label className="tauze-label" htmlFor="cal-min">
                  Idade mínima (meses)
                </label>
                <input
                  id="cal-min"
                  type="number"
                  min={0}
                  className="tauze-input"
                  value={form.idade_min_meses}
                  onChange={(e) => setForm({ ...form, idade_min_meses: e.target.value })}
                />
              </div>
              <div className="tauze-field-group">
                <label className="tauze-label" htmlFor="cal-max">
                  Idade máxima (meses, opcional)
                </label>
                <input
                  id="cal-max"
                  type="number"
                  min={0}
                  className="tauze-input"
                  value={form.idade_max_meses}
                  onChange={(e) => setForm({ ...form, idade_max_meses: e.target.value })}
                />
              </div>
              <div className="tauze-field-group">
                <label className="tauze-label" htmlFor="cal-int">
                  Repetir a cada (dias; vazio = dose única)
                </label>
                <input
                  id="cal-int"
                  type="number"
                  min={1}
                  className="tauze-input"
                  value={form.intervalo_dias}
                  onChange={(e) => setForm({ ...form, intervalo_dias: e.target.value })}
                />
              </div>
              <div className="tauze-field-group" style={{ justifyContent: 'flex-end' }}>
                <label className="tauze-label" htmlFor="cal-obr">
                  <input
                    id="cal-obr"
                    type="checkbox"
                    checked={form.obrigatoria}
                    onChange={(e) => setForm({ ...form, obrigatoria: e.target.checked })}
                  />{' '}
                  Obrigatória
                </label>
              </div>
            </div>
            <button
              type="button"
              className="primary-btn"
              disabled={salvando}
              onClick={adicionar}
              style={{ marginTop: 12 }}
            >
              <Plus size={16} /> Adicionar ao calendário
            </button>
          </section>
        )}
      </div>
    </SidePanel>
  );
};
