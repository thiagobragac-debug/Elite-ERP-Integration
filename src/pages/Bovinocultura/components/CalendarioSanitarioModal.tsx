import { concordar } from '../../../lib/concordar';
import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { CalendarCheck, CalendarPlus, Pencil, Plus, Trash2 } from 'lucide-react';
import toast from 'react-hot-toast';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { supabase } from '../../../lib/supabase';
import { useEnvioUnico } from '../../../hooks/useEnvioUnico';
import {
  ESPECIE_DO_CADASTRO,
  filtroDeEspecie,
  soDaEspecie,
  nomeDaCategoria,
} from '../../../constants/especies';
import { useFarmFilter } from '../../../hooks/useFarmFilter';
import { usePermissions } from '../../../hooks/usePermissions';
import { useConfirm } from '../../../contexts/ConfirmContext';
import { formatDateBR, hojeBrasilia } from '../../../utils/date';
import { tiposDeManejo } from '../../../constants/sanidade';
import { MODELOS_CALENDARIO, OBS_MODELO } from '../../../utils/sanidadeProtocolo';
import { traduzErroEstoque } from '../../../lib/estoqueErros';
import { lerTudo, lerPorIds } from '../../../utils/supabasePaging';
import { CampoNumero } from '../../../components/Form/CampoNumero';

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
  ativo: boolean;
  produto_id: string | null;
  tipo: string | null;
  mes_campanha: number[] | null;
  bloqueia_embarque: boolean;
  observacao: string | null;
}

type Situacao = 'FORA_DO_PRAZO' | 'NUNCA' | 'VENCIDA' | 'A_VENCER';

interface Pendencia {
  item_id: string;
  item_nome: string;
  obrigatoria: boolean;
  animal_id: string;
  brinco: string | null;
  lote_id: string | null;
  lote_nome: string | null;
  vencimento: string | null;
  situacao: Situacao;
  idade_meses: number | null;
  agendado_para: string | null;
}

const SITUACAO: Record<Situacao, { rotulo: string; cor: string; ordem: number }> = {
  FORA_DO_PRAZO: { rotulo: 'Fora do prazo', cor: 'hsl(var(--destructive))', ordem: 0 },
  VENCIDA: { rotulo: 'Vencida', cor: 'hsl(var(--destructive))', ordem: 1 },
  NUNCA: { rotulo: 'Sem registro', cor: 'hsl(var(--warning, 38 92% 50%))', ordem: 2 },
  A_VENCER: { rotulo: 'A vencer', cor: 'hsl(var(--muted-foreground))', ordem: 3 },
};

const MESES = ['Jan', 'Fev', 'Mar', 'Abr', 'Mai', 'Jun', 'Jul', 'Ago', 'Set', 'Out', 'Nov', 'Dez'];

const VAZIO = {
  nome: '',
  titulo_busca: '',
  categoria: '',
  sexo: '' as '' | 'M' | 'F',
  idade_min_meses: '0',
  idade_max_meses: '',
  intervalo_dias: '',
  obrigatoria: false,
  produto_id: '',
  tipo: 'vacina',
  mes_campanha: [] as number[],
  bloqueia_embarque: false,
};

const hojeISO = () => hojeBrasilia();

/** Calendário sanitário da fazenda: o veterinário cadastra o que vale; o sistema aponta quem está atrasado. */
export const CalendarioSanitarioModal: React.FC<{
  isOpen: boolean;
  onClose: () => void;
  onChange?: () => void;
}> = ({ isOpen, onClose, onChange }) => {
  const { activeTenantId, activeFarmId, especieId } = useFarmFilter();
  const { can } = usePermissions();
  const { confirm } = useConfirm();
  const canWrite = can('bovinocultura_sanidade', 'write');
  const canDelete = can('bovinocultura_sanidade', 'delete');
  const [itens, setItens] = useState<Item[]>([]);
  const [pendencias, setPendencias] = useState<Pendencia[]>([]);
  const [produtos, setProdutos] = useState<{ id: string; nome: string }[]>([]);
  const [form, setForm] = useState(VAZIO);
  const [editandoId, setEditandoId] = useState<string | null>(null);
  const [salvando, setSalvando] = useState(false);

  const carregar = useCallback(async () => {
    const db = supabase as any;
    const [it, pe, pr] = await Promise.all([
      soDaEspecie(db.from('calendario_sanitario').select('*'), especieId).order('nome'),
      db.rpc('sanidade_calendario_pendencias', {
        p_dias_aviso: 30,
        ...filtroDeEspecie(especieId),
      }),
      lerTudo<any>(
        db
          .from('produtos')
          .select('id, nome')
          .eq('is_storable', true)
          .eq('is_active', true)
          .is('deleted_at', null)
          .order('nome')
          .order('id')
      ),
    ]);
    if (it.error) {
      toast.error('Não foi possível carregar o calendário sanitário.');
    } else {
      setItens(it.data ?? []);
    }
    setPendencias(pe.error ? [] : (pe.data ?? []));
    setProdutos(pr.data ?? []);
  }, [especieId]);

  useEffect(() => {
    if (isOpen) {
      // eslint-disable-next-line react-hooks/set-state-in-effect -- carrega o calendário ao abrir o painel
      void carregar();
    }
  }, [isOpen, carregar]);

  // Pendências agrupadas por lote e por item (quem está atrasado, com a contagem).
  const grupos = useMemo(() => {
    const mapa = new Map<
      string,
      {
        chave: string;
        item_id: string;
        item_nome: string;
        lote_id: string | null;
        lote_nome: string;
        situacao: Situacao;
        obrigatoria: boolean;
        animais: Pendencia[];
        agendado_para: string | null;
      }
    >();
    for (const p of pendencias) {
      // quem já foi agendado fica em outro grupo: senão o botão some para os que ainda faltam
      const chave = `${p.item_id}|${p.lote_id ?? 'sem-lote'}|${p.situacao}|${p.agendado_para ?? ''}`;
      const g = mapa.get(chave) ?? {
        chave,
        item_id: p.item_id,
        item_nome: p.item_nome,
        lote_id: p.lote_id,
        lote_nome: p.lote_nome ?? 'Sem lote',
        situacao: p.situacao,
        obrigatoria: p.obrigatoria,
        animais: [],
        agendado_para: p.agendado_para,
      };
      g.animais.push(p);
      mapa.set(chave, g);
    }
    return [...mapa.values()].sort(
      (a, b) =>
        SITUACAO[a.situacao].ordem - SITUACAO[b.situacao].ordem ||
        Number(b.obrigatoria) - Number(a.obrigatoria) ||
        a.lote_nome.localeCompare(b.lote_nome)
    );
  }, [pendencias]);

  const foraDoPrazo = pendencias.filter((p) => p.situacao === 'FORA_DO_PRAZO').length;

  const { enviar, ocupado } = useEnvioUnico();
  const agendar = async (g: (typeof grupos)[number]) => {
    if (!activeTenantId) {
      return;
    }
    const item = itens.find((i) => i.id === g.item_id);
    if (!item) {
      return;
    }
    const produto = produtos.find((p) => p.id === item.produto_id);
    const base = {
      tipo: item.tipo || 'vacina',
      titulo: item.nome,
      produto: produto?.nome,
      produto_id: item.produto_id || null,
      data_manejo: hojeISO(),
      status: 'PENDENTE',
      origem: 'CALENDARIO',
      calendario_item_id: item.id,
      observacao: concordar(
        `Agendado pelo calendário sanitário (${g.animais.length} animal(is) pendente(s)).`
      ),
    };
    // SAN-02: só os animais que estão pendentes. Agendar o LOTE vacinava no sistema quem não podia tomar
    // (ex.: brucelose B19, só para fêmea de 3 a 8 meses, registrada em macho e vaca adulta).
    const ids = g.animais.map((a) => a.animal_id);
    try {
      // A lista junta todas as fazendas do usuário: cada animal é agendado na fazenda em que está.
      const animais = await lerPorIds<{ id: string; fazenda_id: string | null }>(ids, (bloco) =>
        supabase.from('animais').select('id, fazenda_id').in('id', bloco).order('id')
      );
      const porFazenda = new Map<string, string[]>();
      for (const a of animais) {
        const f = a.fazenda_id ?? activeFarmId ?? '';
        porFazenda.set(f, [...(porFazenda.get(f) ?? []), a.id]);
      }
      for (const [fazenda, doGrupo] of porFazenda) {
        const alvo = doGrupo.length > 1 ? { animal_ids: doGrupo } : { animal_id: doGrupo[0] };
        // eslint-disable-next-line no-await-in-loop
        const { error } = await supabase.rpc('register_health_event', {
          p_payload: [{ ...base, ...alvo }],
          p_tenant_id: activeTenantId,
          p_fazenda_id: fazenda || null,
        } as any);
        if (error) {
          throw error;
        }
      }
    } catch (err: any) {
      toast.error(`Não foi possível agendar: ${traduzErroEstoque(err?.message)}`);
      await carregar();
      return;
    }
    toast.success(
      `Manejo agendado para ${ids.length} ${ids.length === 1 ? 'animal' : 'animais'}. Confirme em Sanidade quando aplicar.`
    );
    await carregar();
    onChange?.();
  };

  const validar = () => {
    const min = Number(form.idade_min_meses || 0);
    const max = form.idade_max_meses === '' ? null : Number(form.idade_max_meses);
    const intervalo = form.intervalo_dias === '' ? null : Number(form.intervalo_dias);
    if (!form.nome.trim() || form.titulo_busca.trim().length < 2) {
      toast.error('Informe o nome e o texto que identifica o manejo (ex.: brucelose).');
      return null;
    }
    if (max !== null && max < min) {
      toast.error('A idade máxima não pode ser menor que a mínima.');
      return null;
    }
    if (intervalo !== null && (intervalo < 1 || intervalo > 3650)) {
      toast.error('O intervalo deve ficar entre 1 e 3650 dias.');
      return null;
    }
    return { min, max, intervalo };
  };

  const salvar = async () => {
    const v = validar();
    if (!v) {
      return;
    }
    setSalvando(true);
    const campos = {
      nome: form.nome.trim(),
      titulo_busca: form.titulo_busca.trim(),
      categoria: form.categoria.trim() || null,
      sexo: form.sexo || null,
      idade_min_meses: v.min,
      idade_max_meses: v.max,
      intervalo_dias: v.intervalo,
      obrigatoria: form.obrigatoria,
      produto_id: form.produto_id || null,
      tipo: form.tipo || null,
      mes_campanha: form.mes_campanha.length ? form.mes_campanha : null,
      bloqueia_embarque: form.bloqueia_embarque,
    };
    const db = supabase as any;
    const { error } = editandoId
      ? await db.from('calendario_sanitario').update(campos).eq('id', editandoId)
      : await db.from('calendario_sanitario').insert({
          tenant_id: activeTenantId,
          ...(especieId ? { especie_id: especieId } : {}),
          ...campos,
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
    toast.success(editandoId ? 'Item atualizado.' : 'Item adicionado ao calendário.');
    setForm(VAZIO);
    setEditandoId(null);
    await carregar();
    onChange?.();
  };

  const editar = (i: Item) => {
    setEditandoId(i.id);
    setForm({
      nome: i.nome,
      titulo_busca: i.titulo_busca,
      categoria: i.categoria ?? '',
      sexo: i.sexo ?? '',
      idade_min_meses: String(i.idade_min_meses),
      idade_max_meses: i.idade_max_meses === null ? '' : String(i.idade_max_meses),
      intervalo_dias: i.intervalo_dias === null ? '' : String(i.intervalo_dias),
      obrigatoria: i.obrigatoria,
      produto_id: i.produto_id ?? '',
      tipo: i.tipo ?? 'vacina',
      mes_campanha: i.mes_campanha ?? [],
      bloqueia_embarque: i.bloqueia_embarque,
    });
  };

  const alternarAtivo = async (i: Item) => {
    const { error } = await (supabase as any)
      .from('calendario_sanitario')
      .update({ ativo: !i.ativo })
      .eq('id', i.id);
    if (error) {
      toast.error(`Não foi possível alterar: ${error.message}`);
      return;
    }
    await carregar();
    onChange?.();
  };

  const usarModelo = async (chave: keyof typeof MODELOS_CALENDARIO) => {
    const modelo = MODELOS_CALENDARIO[chave];
    const ok = await confirm({
      title: `Usar o modelo "${modelo.rotulo}"?`,
      description:
        'Os itens entram DESATIVADOS, como sugestão. Revise com o veterinário e ative só o que vale para a sua fazenda. O sistema não traz calendário oficial.',
      confirmText: 'Adicionar sugestões',
      cancelText: 'Cancelar',
    });
    if (!ok) {
      return;
    }
    let novos = 0;
    let falha = '';
    for (const m of modelo.itens) {
      // eslint-disable-next-line no-await-in-loop
      const { error } = await (supabase as any).from('calendario_sanitario').insert({
        tenant_id: activeTenantId,
        ...(especieId ? { especie_id: especieId } : {}),
        ...m,
        ativo: false,
        observacao: OBS_MODELO,
      });
      if (!error) {
        novos += 1;
      } else if (error.code !== '23505') {
        // 23505: o item já estava no calendário
        falha = error.message;
      }
    }
    if (falha) {
      toast.error(`Parte do modelo não entrou no calendário: ${falha}`, { duration: 9000 });
    }
    if (novos || !falha) {
      toast.success(
        novos
          ? concordar(`${novos} sugestão(ões) adicionada(s), desativadas. Revise e ative.`)
          : 'Esse modelo já estava no calendário.'
      );
    }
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

  const ativos = itens.filter((i) => i.ativo).length;
  const modelos = (Object.keys(MODELOS_CALENDARIO) as (keyof typeof MODELOS_CALENDARIO)[]).filter(
    (k) => MODELOS_CALENDARIO[k].especies.includes(especieId ?? ESPECIE_DO_CADASTRO.especie_id)
  );

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      title="Calendário Sanitário"
      subtitle="Defina o que vale para a sua fazenda; o sistema mostra quem está atrasado"
      icon={CalendarCheck}
      hideSubmit
      size="820px"
    >
      <div style={{ gridColumn: 'span 4', display: 'flex', flexDirection: 'column', gap: 24 }}>
        <section>
          <h4 style={{ margin: '0 0 8px' }}>
            Pendências ({pendencias.length})
            {foraDoPrazo > 0 && (
              <span style={{ color: 'hsl(var(--destructive))', marginLeft: 8, fontSize: 13 }}>
                {concordar(`${foraDoPrazo} animal(is) passaram da idade sem a dose`)}
              </span>
            )}
          </h4>
          {ativos === 0 ? (
            <p style={{ color: 'hsl(var(--muted-foreground))', fontSize: 13 }}>
              Nenhum item ativo. O sistema não traz calendário oficial: a obrigatoriedade varia por
              estado. Cadastre abaixo as vacinas e manejos definidos pelo responsável técnico ou use
              um dos modelos sugeridos.
            </p>
          ) : grupos.length === 0 ? (
            <p style={{ color: 'hsl(var(--muted-foreground))', fontSize: 13 }}>
              Nada atrasado nem a vencer nos próximos 30 dias.
            </p>
          ) : (
            <div style={{ maxHeight: 320, overflowY: 'auto', display: 'grid', gap: 8 }}>
              {grupos.map((g) => (
                <div
                  key={g.chave}
                  style={{
                    display: 'flex',
                    justifyContent: 'space-between',
                    alignItems: 'center',
                    gap: 12,
                    fontSize: 13,
                    borderBottom: '1px solid hsl(var(--border) / 0.5)',
                    paddingBottom: 6,
                  }}
                >
                  <span>
                    <strong>{g.item_nome}</strong>
                    {concordar(
                      `${g.obrigatoria ? ' (obrigatória)' : ''} · ${g.lote_nome} · ${g.animais.length} animal(is)`
                    )}
                    <br />
                    <span style={{ color: 'hsl(var(--muted-foreground))' }}>
                      {g.animais
                        .slice(0, 6)
                        .map((a) => `#${a.brinco ?? a.animal_id.slice(0, 6)}`)
                        .join(', ')}
                      {g.animais.length > 6 ? ` e mais ${g.animais.length - 6}` : ''}
                    </span>
                  </span>
                  <span style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
                    <span style={{ color: SITUACAO[g.situacao].cor, whiteSpace: 'nowrap' }}>
                      {SITUACAO[g.situacao].rotulo}
                      {g.animais[0]?.vencimento && g.situacao !== 'FORA_DO_PRAZO'
                        ? ` · ${formatDateBR(g.animais[0].vencimento)}`
                        : ''}
                    </span>
                    {g.agendado_para ? (
                      <span style={{ fontSize: 12 }}>Agendado {formatDateBR(g.agendado_para)}</span>
                    ) : (
                      canWrite &&
                      (g.situacao === 'FORA_DO_PRAZO' ? (
                        <span style={{ fontSize: 12 }}>
                          Passou da idade de aplicação: consulte o veterinário
                        </span>
                      ) : (
                        <button
                          type="button"
                          className="glass-btn secondary"
                          disabled={ocupado('agendar')}
                          onClick={() => enviar('agendar', () => agendar(g))}
                          title="Cria um manejo pendente para estes animais"
                        >
                          <CalendarPlus size={14} /> Agendar para estes animais
                        </button>
                      ))
                    )}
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
                  opacity: i.ativo ? 1 : 0.6,
                }}
              >
                <span>
                  <strong>{i.nome}</strong>
                  {i.obrigatoria ? ' · obrigatória' : ''}
                  {!i.ativo ? ' · desativado' : ''}
                  {i.bloqueia_embarque ? ' · bloqueia embarque' : ''}
                  <br />
                  <span style={{ color: 'hsl(var(--muted-foreground))' }}>
                    {alvo(i)} ·{' '}
                    {i.mes_campanha?.length
                      ? `campanha em ${i.mes_campanha.map((m) => MESES[m - 1]).join(', ')}`
                      : i.intervalo_dias
                        ? `a cada ${i.intervalo_dias} dias`
                        : 'dose única'}{' '}
                    · {i.produto_id ? 'pelo produto do estoque ou ' : ''}manejo com “
                    {i.titulo_busca}” no título
                    {i.observacao ? ` · ${i.observacao}` : ''}
                  </span>
                </span>
                <span style={{ display: 'flex', gap: 6 }}>
                  {canWrite && (
                    <>
                      <button
                        type="button"
                        className="glass-btn secondary"
                        onClick={() => alternarAtivo(i)}
                      >
                        {i.ativo ? 'Desativar' : 'Ativar'}
                      </button>
                      <button
                        type="button"
                        className="glass-btn secondary"
                        aria-label={`Editar ${i.nome}`}
                        onClick={() => editar(i)}
                      >
                        <Pencil size={14} />
                      </button>
                    </>
                  )}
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
                </span>
              </div>
            ))}
          </div>
          {canWrite && (
            <div style={{ marginTop: 12, display: 'flex', gap: 8, flexWrap: 'wrap' }}>
              <span style={{ fontSize: 12, color: 'hsl(var(--muted-foreground))' }}>
                Modelos sugeridos (revisar com o veterinário):
              </span>
              {modelos.map((k) => (
                <button
                  key={k}
                  type="button"
                  className="glass-btn secondary"
                  disabled={ocupado('modelo')}
                  onClick={() => enviar('modelo', () => usarModelo(k))}
                >
                  {MODELOS_CALENDARIO[k].rotulo}
                </button>
              ))}
            </div>
          )}
        </section>

        {canWrite && (
          <section>
            <h4 style={{ margin: '0 0 8px' }}>{editandoId ? 'Editar item' : 'Novo item'}</h4>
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
                <label className="tauze-label" htmlFor="cal-prod">
                  Produto do estoque (opcional)
                </label>
                <select
                  id="cal-prod"
                  className="tauze-input"
                  value={form.produto_id}
                  onChange={(e) => setForm({ ...form, produto_id: e.target.value })}
                >
                  <option value="">Nenhum (vale o texto do manejo)</option>
                  {produtos.map((p) => (
                    <option key={p.id} value={p.id}>
                      {p.nome}
                    </option>
                  ))}
                </select>
              </div>
              <div className="tauze-field-group">
                <label className="tauze-label" htmlFor="cal-tipo">
                  Natureza do manejo
                </label>
                <select
                  id="cal-tipo"
                  className="tauze-input"
                  value={form.tipo}
                  onChange={(e) => setForm({ ...form, tipo: e.target.value })}
                >
                  {tiposDeManejo(especieId).map((t) => (
                    <option key={t.value} value={t.value}>
                      {t.label}
                    </option>
                  ))}
                </select>
              </div>
              <div className="tauze-field-group">
                <label className="tauze-label" htmlFor="cal-cat">
                  Categoria (opcional)
                </label>
                <input
                  id="cal-cat"
                  className="tauze-input"
                  value={form.categoria}
                  placeholder={`Ex.: ${nomeDaCategoria('cria_macho', especieId) ?? 'Bezerro'}`}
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
                <CampoNumero
                  casas={0}
                  id="cal-min"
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
                <CampoNumero
                  casas={0}
                  id="cal-max"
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
                <CampoNumero
                  casas={0}
                  id="cal-int"
                  min={1}
                  className="tauze-input"
                  value={form.intervalo_dias}
                  onChange={(e) => setForm({ ...form, intervalo_dias: e.target.value })}
                />
              </div>
              <div className="tauze-field-group">
                <span className="tauze-label">Meses de campanha (opcional)</span>
                <div style={{ display: 'flex', flexWrap: 'wrap', gap: 6 }}>
                  {MESES.map((nome, idx) => {
                    const mes = idx + 1;
                    const marcado = form.mes_campanha.includes(mes);
                    return (
                      <button
                        key={nome}
                        type="button"
                        className={marcado ? 'primary-btn' : 'glass-btn secondary'}
                        style={{ padding: '2px 8px', fontSize: 12 }}
                        aria-pressed={marcado}
                        onClick={() =>
                          setForm({
                            ...form,
                            mes_campanha: marcado
                              ? form.mes_campanha.filter((m) => m !== mes)
                              : [...form.mes_campanha, mes].sort((a, b) => a - b),
                          })
                        }
                      >
                        {nome}
                      </button>
                    );
                  })}
                </div>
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
                <label className="tauze-label" htmlFor="cal-bloq">
                  <input
                    id="cal-bloq"
                    type="checkbox"
                    checked={form.bloqueia_embarque}
                    onChange={(e) => setForm({ ...form, bloqueia_embarque: e.target.checked })}
                  />{' '}
                  Bloqueia embarque (o romaneio recusa animal com este item em atraso)
                </label>
              </div>
            </div>
            <div style={{ display: 'flex', gap: 8, marginTop: 12 }}>
              <button type="button" className="primary-btn" disabled={salvando} onClick={salvar}>
                <Plus size={16} /> {editandoId ? 'Salvar alterações' : 'Adicionar ao calendário'}
              </button>
              {editandoId && (
                <button
                  type="button"
                  className="glass-btn secondary"
                  onClick={() => {
                    setEditandoId(null);
                    setForm(VAZIO);
                  }}
                >
                  Cancelar edição
                </button>
              )}
            </div>
          </section>
        )}
      </div>
    </SidePanel>
  );
};
