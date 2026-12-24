import React, { useState } from 'react';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { Lock, Unlock, Beef } from 'lucide-react';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { useConfirm } from '../../contexts/ConfirmContext';
import { avisoDivergenciaPeriodos } from '../../utils/periodoContabil';

const MESES = [
  'Janeiro',
  'Fevereiro',
  'Março',
  'Abril',
  'Maio',
  'Junho',
  'Julho',
  'Agosto',
  'Setembro',
  'Outubro',
  'Novembro',
  'Dezembro',
];

interface PeriodoRebanho {
  id: string;
  fazenda_id: string | null;
  ano: number;
  mes: number;
  status: 'FECHADO' | 'ABERTO';
  fechado_em: string | null;
  reaberto_em: string | null;
  motivo_reabertura: string | null;
  resumo: {
    cabecas_ativas?: number;
    pesagens_mes?: number;
    manejos_mes?: number;
    eventos_reprodutivos_mes?: number;
    evolucao?: {
      totais?: {
        saldo_inicial?: number;
        implantacao?: number;
        nascimentos?: number;
        compras?: number;
        mortes?: number;
        vendas?: number;
        saldo_final?: number;
      };
    };
  } | null;
}

/**
 * Fechamento mensal do rebanho: depois de fechado, o servidor recusa incluir, alterar ou excluir
 * pesagem, manejo sanitário e evento reprodutivo daquele mês. Reabrir exige motivo e fica auditado.
 */
export const RebanhoPeriodTab: React.FC = () => {
  const { tenant, farms } = useTenant() as any;
  const { confirm } = useConfirm();
  const queryClient = useQueryClient();

  const hoje = new Date();
  const [ano, setAno] = useState(hoje.getFullYear());
  const [fazendaId, setFazendaId] = useState<string>(''); // '' = todas as fazendas
  const [reabrir, setReabrir] = useState<PeriodoRebanho | null>(null);
  const [motivo, setMotivo] = useState('');

  const { data: periodos = [], isLoading } = useQuery({
    queryKey: ['periodos_rebanho', tenant?.id, ano, fazendaId],
    enabled: !!tenant?.id,
    queryFn: async () => {
      let q = supabase
        .from('periodos_rebanho')
        .select('*')
        .eq('tenant_id', tenant.id)
        .eq('ano', ano);
      q = fazendaId ? q.eq('fazenda_id', fazendaId) : q.is('fazenda_id', null);
      const { data, error } = await q;
      if (error) {
        throw error;
      }
      return (data || []) as PeriodoRebanho[];
    },
  });

  // Fechamento contábil do mesmo ano (geral ou da fazenda escolhida), só para avisar divergência.
  const { data: contabeisFechados = [] } = useQuery({
    queryKey: ['periodos_contabeis', 'aviso-rebanho', tenant?.id, ano, fazendaId],
    enabled: !!tenant?.id,
    queryFn: async () => {
      let q = supabase
        .from('periodos_contabeis')
        .select('mes, fazenda_id, status')
        .eq('tenant_id', tenant.id)
        .eq('ano', ano)
        .eq('status', 'FECHADO');
      q = fazendaId
        ? q.or(`fazenda_id.is.null,fazenda_id.eq.${fazendaId}`)
        : q.is('fazenda_id', null);
      const { data, error } = await q;
      if (error) {
        throw error;
      }
      return (data || []).map((x: any) => x.mes as number);
    },
  });

  const refresh = () => queryClient.invalidateQueries({ queryKey: ['periodos_rebanho'] });

  const fechar = useMutation({
    mutationFn: async (mes: number) => {
      const { error } = await supabase.rpc('rebanho_fechar_periodo', {
        p_fazenda_id: fazendaId || null,
        p_ano: ano,
        p_mes: mes,
      });
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      toast.success('Rebanho fechado para o mês.');
      refresh();
    },
    onError: (e: any) => toast.error(e.message || 'Não foi possível fechar o mês.'),
  });

  const reabrirMut = useMutation({
    mutationFn: async ({ id, motivo: m }: { id: string; motivo: string }) => {
      const { error } = await supabase.rpc('rebanho_reabrir_periodo', { p_id: id, p_motivo: m });
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      toast.success('Mês reaberto. O motivo ficou registrado.');
      setReabrir(null);
      setMotivo('');
      refresh();
    },
    onError: (e: any) => toast.error(e.message || 'Não foi possível reabrir o mês.'),
  });

  const handleFechar = async (mes: number) => {
    const ok = await confirm({
      title: `Fechar ${MESES[mes - 1]}/${ano}`,
      description:
        'Depois de fechado, ninguém consegue incluir, alterar ou excluir pesagens, manejos sanitários e eventos reprodutivos deste mês (nem pela API). Para corrigir será preciso reabrir, informando o motivo.',
      confirmText: 'Sim, fechar o mês',
      cancelText: 'Cancelar',
      variant: 'warning',
    });
    if (ok) {
      fechar.mutate(mes);
    }
  };

  const hojeMes = hoje.getFullYear() * 12 + hoje.getMonth(); // mês corrente (0-based)
  const mesJaTerminou = (m: number) => ano * 12 + (m - 1) < hojeMes;
  const anos = Array.from({ length: 6 }, (_, i) => hoje.getFullYear() - 4 + i);

  return (
    <div className="hub-content animate-fade-in" style={{ padding: 24 }}>
      <div style={{ display: 'flex', alignItems: 'center', gap: 12, marginBottom: 8 }}>
        <Beef size={20} />
        <h3 style={{ margin: 0 }}>Fechamento mensal do rebanho</h3>
      </div>
      <p style={{ margin: '0 0 16px', fontSize: 13, opacity: 0.75, maxWidth: 720 }}>
        Trava pesagens, manejos sanitários e eventos reprodutivos de um mês já conferido. Fica
        registrado quem fechou, quando, o resumo do rebanho naquele momento e, se reabrir, o motivo.
      </p>

      <div
        style={{
          display: 'flex',
          gap: 12,
          alignItems: 'center',
          marginBottom: 16,
          flexWrap: 'wrap',
        }}
      >
        <label style={{ fontSize: 12, fontWeight: 700 }}>
          Ano{' '}
          <select
            className="tauze-input"
            value={ano}
            onChange={(e) => setAno(Number(e.target.value))}
          >
            {anos.map((a) => (
              <option key={a} value={a}>
                {a}
              </option>
            ))}
          </select>
        </label>
        <label style={{ fontSize: 12, fontWeight: 700 }}>
          Fazenda{' '}
          <select
            className="tauze-input"
            value={fazendaId}
            onChange={(e) => setFazendaId(e.target.value)}
          >
            <option value="">Todas as fazendas</option>
            {(farms || []).map((f: any) => (
              <option key={f.id} value={f.id}>
                {f.nome || f.name}
              </option>
            ))}
          </select>
        </label>
      </div>

      <div style={{ overflowX: 'auto' }}>
        <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: 13 }}>
          <thead>
            <tr style={{ textAlign: 'left', borderBottom: '1px solid hsl(var(--border))' }}>
              <th style={{ padding: 10 }}>Mês</th>
              <th style={{ padding: 10 }}>Situação</th>
              <th style={{ padding: 10 }}>Fechado em</th>
              <th style={{ padding: 10 }}>Resumo no fechamento</th>
              <th style={{ padding: 10 }}>Ação</th>
            </tr>
          </thead>
          <tbody>
            {MESES.map((nome, i) => {
              const mes = i + 1;
              const p = periodos.find((x) => x.mes === mes);
              const fechado = p?.status === 'FECHADO';
              const r = p?.resumo || {};
              const aviso = avisoDivergenciaPeriodos(fechado, contabeisFechados.includes(mes));
              return (
                <tr key={mes} style={{ borderBottom: '1px solid hsl(var(--border))' }}>
                  <td style={{ padding: 10, fontWeight: 700 }}>{nome}</td>
                  <td style={{ padding: 10 }}>
                    <span
                      className={`status-pill ${fechado ? 'stopped' : 'active'}`}
                      title={p?.motivo_reabertura ? `Reaberto: ${p.motivo_reabertura}` : undefined}
                    >
                      {fechado ? 'FECHADO' : 'ABERTO'}
                    </span>
                    {!fechado && p?.motivo_reabertura && (
                      <div style={{ fontSize: 11, opacity: 0.7, marginTop: 4 }}>
                        Reaberto: {p.motivo_reabertura}
                      </div>
                    )}
                    {aviso && (
                      <div
                        style={{ fontSize: 11, marginTop: 4, color: 'hsl(var(--warning))' }}
                        title="Aviso: não impede nenhum lançamento"
                      >
                        ⚠ {aviso}
                      </div>
                    )}
                  </td>
                  <td style={{ padding: 10 }}>
                    {fechado && p?.fechado_em
                      ? new Date(p.fechado_em).toLocaleDateString('pt-BR')
                      : '-'}
                  </td>
                  <td style={{ padding: 10, fontSize: 12 }}>
                    {fechado
                      ? `${r.cabecas_ativas ?? 0} cab. ativas · ${r.pesagens_mes ?? 0} pesagens · ${r.manejos_mes ?? 0} manejos · ${r.eventos_reprodutivos_mes ?? 0} eventos reprodutivos${
                          r.evolucao?.totais
                            ? ` · rebanho ${r.evolucao.totais.saldo_inicial ?? 0} + ${(r.evolucao.totais.implantacao ?? 0) + (r.evolucao.totais.nascimentos ?? 0) + (r.evolucao.totais.compras ?? 0)} entradas − ${(r.evolucao.totais.mortes ?? 0) + (r.evolucao.totais.vendas ?? 0)} mortes/vendas = ${r.evolucao.totais.saldo_final ?? 0}`
                            : ''
                        }`
                      : '-'}
                  </td>
                  <td style={{ padding: 10 }}>
                    {fechado ? (
                      <button
                        className="secondary-btn"
                        onClick={() => {
                          setMotivo('');
                          setReabrir(p!);
                        }}
                      >
                        <Unlock size={14} /> Reabrir
                      </button>
                    ) : (
                      <button
                        className="primary-btn"
                        disabled={!mesJaTerminou(mes) || fechar.isPending}
                        title={mesJaTerminou(mes) ? undefined : 'O mês ainda não terminou'}
                        onClick={() => handleFechar(mes)}
                      >
                        <Lock size={14} /> Fechar
                      </button>
                    )}
                  </td>
                </tr>
              );
            })}
          </tbody>
        </table>
        {isLoading && <p style={{ fontSize: 12, opacity: 0.6 }}>Carregando...</p>}
      </div>

      {reabrir && (
        <div
          role="dialog"
          aria-modal="true"
          style={{
            position: 'fixed',
            inset: 0,
            background: 'rgba(0,0,0,0.45)',
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            zIndex: 1000,
          }}
        >
          <div
            style={{
              background: 'hsl(var(--bg-card, 0 0% 100%))',
              borderRadius: 12,
              padding: 24,
              width: 'min(460px, 92vw)',
              boxShadow: '0 20px 50px rgba(0,0,0,0.3)',
            }}
          >
            <h3 style={{ margin: '0 0 6px', fontSize: 16 }}>
              Reabrir {MESES[reabrir.mes - 1]}/{reabrir.ano}
            </h3>
            <p style={{ margin: '0 0 12px', fontSize: 13, opacity: 0.75 }}>
              A reabertura fica registrada (quem, quando e o motivo) e vai para a auditoria.
            </p>
            <textarea
              autoFocus
              className="tauze-input"
              rows={3}
              value={motivo}
              onChange={(e) => setMotivo(e.target.value)}
              placeholder="Motivo da reabertura (obrigatório)"
              style={{ width: '100%' }}
            />
            <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 8, marginTop: 14 }}>
              <button className="secondary-btn" onClick={() => setReabrir(null)}>
                Cancelar
              </button>
              <button
                className="primary-btn"
                disabled={motivo.trim().length < 5 || reabrirMut.isPending}
                onClick={() => reabrirMut.mutate({ id: reabrir.id, motivo: motivo.trim() })}
              >
                Reabrir mês
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
};
