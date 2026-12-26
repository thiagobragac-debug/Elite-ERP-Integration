import React, { useState, useEffect, useRef } from 'react';
import { useQuery } from '@tanstack/react-query';
import { Link } from 'react-router-dom';
import {
  Bell,
  X,
  CheckCircle2,
  CreditCard,
  Scale,
  Beef,
  Clock,
  TrendingUp,
  Wrench,
  UserX,
  CalendarClock,
} from 'lucide-react';
import { descreveProxima, type ItemPlano } from '../../utils/manutencaoFrota';
import { dataBR, formatarCotacao, indicadorPorId } from '../../lib/marketIndicators';
import { AvisosNoAparelho } from './AvisosNoAparelho';
import { LoadingSkeleton } from '../Feedback/LoadingSkeleton';
import { motion, AnimatePresence } from 'framer-motion';
import { supabase } from '../../lib/supabase';
import { useDepoisDaTela } from '../../lib/depoisDaTela';
import { useTenant } from '../../contexts/TenantContext';
import { planoInclui } from '../../utils/menuAcesso';
import { harasContratado } from '../../utils/haras';
import { buscarAvisosDoHaras } from '../../lib/buscarAvisosDoHaras';
import { usePermissions } from '../../hooks/usePermissions';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { useLimiteAnimais, type LimiteAnimais } from '../../hooks/useLimiteAnimais';

import { isValidUUID } from '../../utils/validation';
import { hojeMaisDiasBrasilia, formatDateBR } from '../../utils/date';

interface Notification {
  id: string;
  type: 'alert' | 'info' | 'success' | 'warning';
  title: string;
  description: string;
  time: string;
  read: boolean;
  icon: any;
  /** Onde resolver: aparece como link abaixo do texto. */
  acao?: { rotulo: string; para: string };
}

export const NotificationCenter: React.FC = () => {
  const { activeTenantId, activeFarmId, applyFarmFilter } = useFarmFilter();
  const { userProfile, tenant } = useTenant();
  const temFrota = planoInclui(tenant, 'Frota');
  const { can } = usePermissions();
  const temHaras = harasContratado(tenant) && can('haras', 'read');
  const [open, setOpen] = useState(false);
  // Estado local só do que o usuário fez (dispensar / marcar como lida); a lista vem da query
  const [dismissedIds, setDismissedIds] = useState<string[]>([]);
  const [readIds, setReadIds] = useState<string[]>([]);

  // As notificações não são o conteúdo da tela: esperam a página terminar e ficam em cache por 2 min.
  const ready = useDepoisDaTela();
  const { data: salvas = [] } = useQuery({
    queryKey: ['notificacoes_usuario', userProfile?.id],
    enabled: !!userProfile?.id && ready,
    queryFn: async () => {
      const { data, error } = await (supabase as any)
        .from('notificacoes_usuario')
        .select('notificacao_id, dispensada')
        .order('atualizada_em', { ascending: false })
        .limit(500);
      // sem a tabela (banco antigo) só deixa de lembrar
      return error ? [] : ((data ?? []) as { notificacao_id: string; dispensada: boolean }[]);
    },
  });
  const lembrar = (ids: string[], dispensada: boolean) => {
    if (ids.length === 0) {
      return;
    }
    void (supabase as any)
      .from('notificacoes_usuario')
      .upsert(
        ids.map((id) => ({
          user_id: userProfile?.id,
          notificacao_id: id,
          dispensada,
          atualizada_em: new Date().toISOString(),
        })),
        { onConflict: 'user_id,notificacao_id' }
      )
      .then(() => undefined);
  };
  const ref = useRef<HTMLDivElement>(null);
  // Em tela estreita o sino fica longe da borda: o painel anda para a direita para caber
  const [recuo, setRecuo] = useState(0);
  const alternar = () => {
    const direita = ref.current?.getBoundingClientRect().right ?? 0;
    setRecuo(Math.min(0, direita - Math.min(380, window.innerWidth - 16) - 8));
    setOpen((v) => !v);
  };

  const validTenant = !!activeTenantId && isValidUUID(activeTenantId);
  const { data: fetched, isLoading } = useQuery({
    queryKey: ['notifications', activeTenantId, activeFarmId, temFrota, temHaras],
    enabled: ready && validTenant,
    staleTime: 2 * 60 * 1000,
    queryFn: () => fetchNotifications(),
  });
  const loading = validTenant && (!ready || isLoading);

  const limites = useLimiteAnimais();
  // a lista é nova a cada desenho: o texto é que diz se algo mudou
  const chaveDosLimites = JSON.stringify(limites);
  const doLimite = React.useMemo<Notification[]>(
    () =>
      (JSON.parse(chaveDosLimites) as LimiteAnimais[]).map((limite) => ({
        // o número entra no id: dispensado, só volta se o rebanho ou o plano mudar
        id: `limite-animais-${limite.criacao === 'bovinos' ? '' : `${limite.criacao}-`}${limite.atual}-${limite.limite}`,
        type: limite.situacao === 'bloqueado' ? 'alert' : 'warning',
        title: limite.titulo,
        description: limite.texto,
        time: 'Plano',
        read: false,
        icon: Beef,
        acao: { rotulo: 'Ver planos', para: '/admin/assinatura' },
      })),
    [chaveDosLimites]
  );

  const notifications = React.useMemo(
    () =>
      [...doLimite, ...(fetched ?? [])]
        .filter(
          (n) =>
            !dismissedIds.includes(n.id) &&
            !salvas.some((x) => x.dispensada && x.notificacao_id === n.id)
        )
        .map((n) =>
          readIds.includes(n.id) || salvas.some((x) => x.notificacao_id === n.id)
            ? { ...n, read: true }
            : n
        ),
    [doLimite, fetched, dismissedIds, readIds, salvas]
  );

  useEffect(() => {
    const handler = (e: MouseEvent) => {
      if (ref.current && !ref.current.contains(e.target as Node)) {
        setOpen(false);
      }
    };
    document.addEventListener('mousedown', handler);
    return () => document.removeEventListener('mousedown', handler);
  }, []);

  const fetchNotifications = async (): Promise<Notification[]> => {
    const notes: Notification[] = [];
    try {
      let billsQuery = supabase
        .from('contas_pagar')
        .select('id, descricao, data_vencimento, valor_total')
        .eq('tenant_id', activeTenantId)
        .eq('status', 'PENDENTE')
        .lt(
          'data_vencimento',
          new Date().toLocaleDateString('en-CA', { timeZone: 'America/Sao_Paulo' })
        )
        .order('data_vencimento', { ascending: true })
        .limit(15);

      let weightsQuery = supabase
        .from('pesagens')
        .select('id, created_at, peso')
        .eq('tenant_id', activeTenantId)
        .order('created_at', { ascending: false })
        .limit(10);

      let animalsQuery = supabase
        .from('animais')
        .select('id, brinco, created_at')
        .eq('tenant_id', activeTenantId)
        .order('created_at', { ascending: false })
        .limit(10);

      billsQuery = applyFarmFilter(billsQuery);
      weightsQuery = applyFarmFilter(weightsQuery);
      animalsQuery = applyFarmFilter(animalsQuery);

      // Alertas de preço do Mercado que dispararam nos últimos 7 dias (avaliados no servidor)
      const desde = new Date(Date.now() - 7 * 86_400_000).toISOString();
      const alertsQuery = supabase
        .from('market_alerts')
        .select('id, indicator, tipo, target_price, direction, triggered_at, triggered_value')
        .eq('tenant_id', activeTenantId)
        .eq('is_active', false)
        .gte('triggered_at', desde)
        .order('triggered_at', { ascending: false })
        .limit(10);

      const [billsResult, weightsResult, animalsResult, alertsResult] = await Promise.all([
        billsQuery,
        weightsQuery,
        animalsQuery,
        alertsQuery,
      ]);

      (alertsResult.data || []).forEach((a: any) =>
        notes.push({
          id: `mkt-${a.id}`,
          type: 'alert',
          title: 'Alvo de preço atingido',
          description:
            a.tipo === 'MARGEM_LOTE'
              ? `Margem do lote ${a.direction === 'UP' ? 'subiu' : 'caiu'} até R$ ${String(a.target_price).replace('.', ',')} por @ · hoje ${formatarCotacao(a.triggered_value)}`
              : a.tipo === 'BASE'
                ? `Base da praça ${a.direction === 'UP' ? 'subiu' : 'caiu'} até ${formatarCotacao(a.target_price)} por @ · base ${formatarCotacao(a.triggered_value)}`
                : a.tipo === 'RELACAO_TROCA'
                  ? `Relação de troca ${indicadorPorId(a.indicator)?.nome ?? a.indicator} ${a.direction === 'UP' ? 'subiu' : 'caiu'} até ${String(a.target_price).replace('.', ',')} @ por bezerro · hoje ${String(a.triggered_value).replace('.', ',')} @`
                  : `${indicadorPorId(a.indicator)?.nome ?? a.indicator} ${a.direction === 'UP' ? 'subiu' : 'caiu'} até ${formatarCotacao(a.target_price)} · cotação ${formatarCotacao(a.triggered_value)}`,
          time: dataBR(a.triggered_at),
          // não lida enquanto tiver até 48 h
          read: Date.now() - new Date(a.triggered_at).getTime() > 2 * 86_400_000,
          icon: TrendingUp,
        })
      );

      // Coleta de cotações parada ou atrasada: só a administração da plataforma recebe (o servidor recusa os demais)
      if (userProfile?.role === 'SAAS_ADMIN') {
        const { data: saude } = await supabase.rpc('mercado_saude_coleta');
        if (saude?.avisar) {
          const faltando = (saude.faltando ?? []) as string[];
          notes.push({
            id: `coleta-${saude.dia_cobrado}-${saude.falhas_seguidas}`,
            type: 'alert',
            title: 'Coleta de cotações com problema',
            description:
              faltando.length > 0
                ? `Sem a cotação de ${dataBR(saude.dia_cobrado)}: ${faltando.map((i) => indicadorPorId(i)?.nome ?? i).join(', ')}.`
                : `${saude.falhas_seguidas} coletas seguidas sem trazer a cotação do dia.`,
            time: dataBR(saude.dia_cobrado),
            read: false,
            icon: TrendingUp,
          });
        }
      }

      // Alçada: o que espera a decisão de quem está logado e o que passou do SLA da etapa (escalonado para a
      // administração). Lido do servidor, que aplica as mesmas regras de quem pode decidir. Falha silenciosa.
      try {
        const { data: pendencias } = await supabase.rpc('aprovacao_pendencias');
        (pendencias || []).slice(0, 15).forEach((a: any) => {
          const valor = Number(a.valor || 0).toLocaleString('pt-BR', {
            style: 'currency',
            currency: 'BRL',
          });
          const etapa = a.total_etapas > 1 ? ` · etapa ${a.etapa} de ${a.total_etapas}` : '';
          const sla = a.sla_horas ? ` · prazo de ${a.sla_horas} h` : '';
          const escalonada = a.papel === 'escalonada';
          notes.push({
            id: `aprov-${a.queue_id}-${a.etapa}`,
            type: a.vencida ? 'alert' : 'warning',
            title: escalonada
              ? 'Aprovação vencida sem decisão'
              : a.vencida
                ? 'Aprovação com prazo vencido'
                : 'Aprovação aguardando você',
            description: `${a.tipo} · ${valor}${etapa}${a.vencida ? sla : ''}${escalonada ? ' — escalonada para a administração.' : '.'}`,
            time: dataBR(a.desde),
            read: false,
            icon: CheckCircle2,
          });
        });
      } catch (e) {
        console.warn('[Notificações] Pendências de aprovação indisponíveis', e);
      }

      // Frota: serviços do plano preventivo vencidos e CNH de operadores vencida ou a vencer.
      // Falha silenciosa (banco sem as migrations da Frota): só deixa de avisar.
      if (temFrota) {
        try {
          let planoQuery = supabase
            .from('vw_frota_plano_preventivo')
            .select('*')
            .eq('tenant_id', activeTenantId)
            .eq('ativo', true)
            .neq('maquina_status', 'inactive')
            .eq('situacao', 'VENCIDA')
            .limit(10);
          planoQuery = applyFarmFilter(planoQuery);
          const cnhQuery = supabase
            .from('vw_frota_operadores')
            .select('id, nome, situacao_cnh, dias_cnh')
            .eq('tenant_id', activeTenantId)
            .eq('ativo', true)
            .in('situacao_cnh', ['VENCIDA', 'VENCE_EM_BREVE'])
            .order('cnh_validade', { ascending: true })
            .limit(10);
          const [planoRes, cnhRes] = await Promise.all([planoQuery, cnhQuery]);
          ((planoRes.data || []) as ItemPlano[]).forEach((i) =>
            notes.push({
              id: `frota-plano-${i.id}`,
              type: 'alert',
              title: 'Manutenção preventiva vencida',
              description: `${i.maquina_nome} · ${i.descricao} — ${descreveProxima(i)}`,
              time: 'Plano preventivo',
              read: false,
              icon: Wrench,
            })
          );
          (cnhRes.data || []).forEach((o: any) =>
            notes.push({
              id: `frota-cnh-${o.id}`,
              type: o.situacao_cnh === 'VENCIDA' ? 'alert' : 'warning',
              title: o.situacao_cnh === 'VENCIDA' ? 'CNH vencida' : 'CNH vence em breve',
              description:
                o.situacao_cnh === 'VENCIDA'
                  ? `${o.nome}: CNH vencida há ${-o.dias_cnh} ${-o.dias_cnh === 1 ? 'dia' : 'dias'}.`
                  : `${o.nome}: CNH vence em ${o.dias_cnh} ${o.dias_cnh === 1 ? 'dia' : 'dias'}.`,
              time: 'Operadores',
              read: false,
              icon: UserX,
            })
          );
        } catch (e) {
          console.warn('[Notificações] Frota indisponível', e);
        }

        // Frota: documentos, pneus, checklist reprovado (7 dias) e bomba com diferença.
        try {
          const desde7 = hojeMaisDiasBrasilia(-7);
          const [docRes, pneuRes, chkRes, bombaRes] = await Promise.all([
            applyFarmFilter(
              supabase
                .from('vw_frota_documentos')
                .select('id, tipo, maquina_nome, situacao, dias')
                .eq('tenant_id', activeTenantId)
                .eq('ativo', true)
                .neq('maquina_status', 'inactive')
                .in('situacao', ['VENCIDO', 'VENCE_EM_BREVE'])
                .order('validade', { ascending: true })
                .limit(10)
            ),
            applyFarmFilter(
              supabase
                .from('vw_frota_pneus')
                .select('id, posicao, numero_fogo, maquina_nome')
                .eq('tenant_id', activeTenantId)
                .eq('situacao', 'TROCAR')
                .limit(10)
            ),
            applyFarmFilter(
              supabase
                .from('vw_frota_checklists')
                .select('id, maquina_nome, data')
                .eq('tenant_id', activeTenantId)
                .eq('status', 'BLOQUEIO')
                .gte('data', desde7)
                .order('data', { ascending: false })
                .limit(10)
            ),
            applyFarmFilter(
              supabase
                .from('vw_frota_bomba_fechamento')
                .select('id, deposito_nome, diferenca, data_fim, situacao')
                .eq('tenant_id', activeTenantId)
                .neq('situacao', 'OK')
                .gte('data_fim', desde7)
                .limit(10)
            ),
          ]);
          (docRes.data || []).forEach((d: any) =>
            notes.push({
              id: `frota-doc-${d.id}`,
              type: d.situacao === 'VENCIDO' ? 'alert' : 'warning',
              title: d.situacao === 'VENCIDO' ? 'Documento vencido' : 'Documento vence em breve',
              description:
                d.situacao === 'VENCIDO'
                  ? `${d.maquina_nome}: ${String(d.tipo).toLowerCase()} vencido há ${-d.dias} ${-d.dias === 1 ? 'dia' : 'dias'}.`
                  : `${d.maquina_nome}: ${String(d.tipo).toLowerCase()} vence em ${d.dias} ${d.dias === 1 ? 'dia' : 'dias'}.`,
              time: 'Documentos da frota',
              read: false,
              icon: Wrench,
            })
          );
          (pneuRes.data || []).forEach((p: any) =>
            notes.push({
              id: `frota-pneu-${p.id}`,
              type: 'alert',
              title: 'Pneu para trocar',
              description: `${p.maquina_nome || 'Pneu'} · ${p.posicao || ''} (${p.numero_fogo || 'sem nº de fogo'}) passou da vida útil prevista.`,
              time: 'Pneus',
              read: false,
              icon: Wrench,
            })
          );
          (chkRes.data || []).forEach((c: any) =>
            notes.push({
              id: `frota-chk-${c.id}`,
              type: 'alert',
              title: 'Checklist reprovado',
              description: `${c.maquina_nome} não deve operar até a manutenção avaliar (${dataBR(c.data)}).`,
              time: 'Checklist',
              read: false,
              icon: Wrench,
            })
          );
          (bombaRes.data || []).forEach((b: any) =>
            notes.push({
              id: `frota-bomba-${b.id}`,
              type: 'warning',
              title: 'Bomba interna com diferença',
              description: `${b.deposito_nome}: ${Number(b.diferenca).toLocaleString('pt-BR', { maximumFractionDigits: 1 })} L de diferença entre a bomba e o estoque.`,
              time: 'Bomba interna',
              read: false,
              icon: Wrench,
            })
          );
        } catch (e) {
          console.warn('[Notificações] Controles da frota indisponíveis', e);
        }
      }

      // Haras: prazo da associação, parto próximo e éguas do dia. Falha silenciosa, como na Frota.
      if (temHaras) {
        try {
          const doHaras = await buscarAvisosDoHaras(activeFarmId || null, {
            registros: can('bovinocultura_animais', 'read'),
            reproducao: can('bovinocultura_reproducao', 'read'),
          });
          doHaras
            .slice(0, 15)
            .forEach((a) => notes.push({ ...a, read: false, icon: CalendarClock }));
        } catch (e) {
          console.warn('[Notificações] Haras indisponível', e);
        }
      }

      const bills = billsResult.data || [];
      bills.forEach((b) =>
        notes.push({
          id: `bill-${b.id}`,
          type: 'alert',
          title: 'Conta em Atraso',
          description: `${b.descricao} · ${Number(b.valor_total).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })}`,
          time: formatDateBR(b.data_vencimento),
          read: false,
          icon: CreditCard,
        })
      );

      const weights = weightsResult.data || [];
      const porDia = new Map<string, number>();
      weights.forEach((w) => {
        const dia = new Date(w.created_at).toLocaleDateString('pt-BR');
        porDia.set(dia, (porDia.get(dia) ?? 0) + 1);
      });
      porDia.forEach((qtd, dia) =>
        notes.push({
          id: `pesagens-${dia}-${qtd}`,
          type: 'info',
          title: qtd === 1 ? 'Nova pesagem registrada' : 'Pesagens registradas',
          description:
            qtd === 1
              ? '1 pesagem lançada no sistema.'
              : `${qtd >= 10 ? '10 ou mais' : qtd} pesagens lançadas no sistema.`,
          time: dia,
          read: false,
          icon: Scale,
        })
      );

      const animals = animalsResult.data || [];
      const animaisPorDia = new Map<string, string[]>();
      animals.forEach((a) => {
        const dia = new Date(a.created_at).toLocaleDateString('pt-BR');
        animaisPorDia.set(dia, [...(animaisPorDia.get(dia) ?? []), `#${a.brinco}`]);
      });
      animaisPorDia.forEach((brincos, dia) =>
        notes.push({
          id: `animais-${dia}-${brincos.length}`,
          type: 'success',
          title: brincos.length === 1 ? 'Animal cadastrado' : 'Animais cadastrados',
          description:
            brincos.length === 1
              ? `Brinco ${brincos[0]} adicionado ao rebanho.`
              : `${brincos.length >= 10 ? '10 ou mais' : brincos.length} animais: ${brincos.slice(0, 3).join(', ')}…`,
          time: dia,
          read: true,
          icon: Beef,
        })
      );
    } catch (err) {
      console.error(err);
    }
    notes.sort((a, b) => (a.read ? 1 : -1));
    return notes;
  };

  const unreadCount = notifications.filter((n) => !n.read).length;
  const markAllRead = () => {
    const naoLidas = notifications.filter((n) => !n.read).map((n) => n.id);
    setReadIds(notifications.map((n) => n.id));
    lembrar(naoLidas, false);
  };
  const dismiss = (id: string) => {
    setDismissedIds((prev) => [...prev, id]);
    lembrar([id], true);
  };

  const typeConfig = {
    alert: { color: '#ef4444', bg: '#ef444415' },
    warning: { color: '#f59e0b', bg: '#f59e0b15' },
    info: { color: '#3b82f6', bg: '#3b82f615' },
    success: { color: '#10b981', bg: '#10b98115' },
  };

  return (
    <div style={{ position: 'relative' }} ref={ref}>
      <button
        className="action-btn"
        onClick={alternar}
        style={{ position: 'relative' }}
        title="Central de Notificações"
      >
        <Bell size={20} />
        {unreadCount > 0 && (
          <span
            style={{
              position: 'absolute',
              top: '2px',
              right: '2px',
              width: '16px',
              height: '16px',
              borderRadius: '50%',
              background: '#ef4444',
              color: '#fff',
              fontSize: '0.6rem',
              fontWeight: 900,
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'center',
              border: '2px solid hsl(var(--bg-main))',
            }}
          >
            {unreadCount}
          </span>
        )}
      </button>

      <AnimatePresence>
        {open && (
          <motion.div
            initial={{ opacity: 0, y: -10, scale: 0.95 }}
            animate={{ opacity: 1, y: 0, scale: 1 }}
            exit={{ opacity: 0, y: -10, scale: 0.95 }}
            style={{
              position: 'absolute',
              right: recuo,
              top: 'calc(100% + 12px)',
              width: 'min(380px, calc(100vw - 16px))',
              zIndex: 9999,
              background: 'hsl(var(--bg-card))',
              border: '1px solid hsl(var(--border))',
              borderRadius: '20px',
              boxShadow: '0 20px 60px rgba(0,0,0,0.3)',
              overflow: 'hidden',
            }}
          >
            <div
              style={{
                padding: '12px 16px',
                borderBottom: '1px solid hsl(var(--border))',
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'space-between',
                background: 'hsl(var(--bg-card))',
                position: 'sticky',
                top: 0,
                zIndex: 10,
              }}
            >
              <div>
                <div
                  style={{ fontWeight: 700, fontSize: '0.85rem', color: 'hsl(var(--text-main))' }}
                >
                  Notificações
                </div>
                <div
                  style={{
                    fontSize: '0.7rem',
                    color: 'hsl(var(--text-muted))',
                    fontWeight: 500,
                    marginTop: '2px',
                  }}
                >
                  {unreadCount > 0 ? `${unreadCount} não lidas` : 'Tudo em dia'}
                </div>
              </div>
              {unreadCount > 0 && (
                <button
                  onClick={markAllRead}
                  style={{
                    fontSize: '0.65rem',
                    fontWeight: 600,
                    color: 'hsl(var(--brand))',
                    padding: '4px 8px',
                    borderRadius: '6px',
                    transition: 'background 0.2s',
                  }}
                  onMouseEnter={(e) =>
                    (e.currentTarget.style.background = 'hsl(var(--brand) / 0.1)')
                  }
                  onMouseLeave={(e) => (e.currentTarget.style.background = 'transparent')}
                >
                  Marcar lidas
                </button>
              )}
            </div>

            <AvisosNoAparelho tenantId={activeTenantId} />

            {/* List */}
            <div style={{ maxHeight: '400px', overflowY: 'auto' }}>
              {loading ? (
                <LoadingSkeleton variant="table" rows={3} columns={2} fullScreen={false} />
              ) : notifications.length === 0 ? (
                <div
                  style={{ padding: '40px', textAlign: 'center', color: 'hsl(var(--text-muted))' }}
                >
                  <CheckCircle2
                    size={40}
                    style={{
                      margin: '0 auto 12px',
                      opacity: 0.3,
                      display: 'block',
                      color: '#10b981',
                    }}
                  />
                  <p
                    style={{ fontWeight: 800, fontSize: '0.9rem', color: 'hsl(var(--text-main))' }}
                  >
                    Tudo certo por aqui!
                  </p>
                  <p style={{ fontSize: '0.8rem', marginTop: '4px' }}>
                    Nenhum alerta ou notificação pendente.
                  </p>
                </div>
              ) : (
                notifications.map((n) => {
                  const cfg = typeConfig[n.type];
                  return (
                    <div
                      key={n.id}
                      style={{
                        padding: '12px 16px',
                        borderBottom: '1px solid hsl(var(--border))',
                        display: 'flex',
                        gap: '12px',
                        alignItems: 'flex-start',
                        background: n.read ? 'transparent' : 'hsl(var(--brand) / 0.03)',
                        transition: 'background 0.2s',
                        cursor: 'pointer',
                      }}
                      onMouseEnter={(e) => {
                        if (n.read) {
                          e.currentTarget.style.background = 'hsl(var(--border) / 0.3)';
                        }
                      }}
                      onMouseLeave={(e) => {
                        e.currentTarget.style.background = n.read
                          ? 'transparent'
                          : 'hsl(var(--brand) / 0.03)';
                      }}
                    >
                      <div
                        style={{
                          width: '32px',
                          height: '32px',
                          borderRadius: '8px',
                          flexShrink: 0,
                          display: 'flex',
                          alignItems: 'center',
                          justifyContent: 'center',
                          background: cfg.bg,
                          color: cfg.color,
                        }}
                      >
                        <n.icon size={14} />
                      </div>
                      <div style={{ flex: 1 }}>
                        <div
                          style={{
                            display: 'flex',
                            justifyContent: 'space-between',
                            alignItems: 'flex-start',
                          }}
                        >
                          <span
                            style={{
                              fontSize: '0.8rem',
                              fontWeight: 600,
                              color: 'hsl(var(--text-main))',
                              display: 'flex',
                              alignItems: 'center',
                              gap: '6px',
                            }}
                          >
                            {n.title}
                            {!n.read && (
                              <span
                                style={{
                                  width: '6px',
                                  height: '6px',
                                  borderRadius: '50%',
                                  background: 'hsl(var(--brand))',
                                  display: 'inline-block',
                                }}
                              />
                            )}
                          </span>
                          <button
                            onClick={(e) => {
                              e.stopPropagation();
                              dismiss(n.id);
                            }}
                            style={{
                              color: 'hsl(var(--text-muted))',
                              padding: '2px',
                              transition: 'color 0.2s',
                            }}
                            onMouseEnter={(e) =>
                              (e.currentTarget.style.color = 'hsl(var(--text-main))')
                            }
                            onMouseLeave={(e) =>
                              (e.currentTarget.style.color = 'hsl(var(--text-muted))')
                            }
                          >
                            <X size={12} />
                          </button>
                        </div>
                        <p
                          style={{
                            fontSize: '0.75rem',
                            color: 'hsl(var(--text-muted))',
                            margin: '2px 0 4px',
                            fontWeight: 400,
                            lineHeight: 1.4,
                          }}
                        >
                          {n.description}
                        </p>
                        {n.acao && (
                          <Link
                            to={n.acao.para}
                            onClick={() => setOpen(false)}
                            style={{
                              display: 'inline-block',
                              margin: '0 0 4px',
                              fontSize: '0.75rem',
                              fontWeight: 700,
                              color: 'hsl(var(--brand))',
                            }}
                          >
                            {n.acao.rotulo}
                          </Link>
                        )}
                        <span
                          style={{
                            fontSize: '0.65rem',
                            color: 'hsl(var(--text-muted))',
                            fontWeight: 500,
                            display: 'flex',
                            alignItems: 'center',
                            gap: '4px',
                          }}
                        >
                          <Clock size={10} />
                          {n.time}
                        </span>
                      </div>
                    </div>
                  );
                })
              )}
            </div>
          </motion.div>
        )}
      </AnimatePresence>
    </div>
  );
};
