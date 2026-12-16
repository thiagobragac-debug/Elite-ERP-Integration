import React from 'react';
import { useQuery } from '@tanstack/react-query';
import { ShieldAlert } from 'lucide-react';
import { supabase } from '../../../../lib/supabase';
import { EmptyState } from '../../../../components/Feedback/EmptyState';
import { useTenantCore } from '../../../../contexts/TenantContext';

interface AcessoSuporteLinha {
  id: string;
  created_at: string;
  tipo: 'inicio' | 'fim' | 'mfa' | 'acao';
  motivo: string | null;
  expira_em: string | null;
  origem: string | null;
  detalhe: string | null;
}

const formatarDataHora = (iso: string | null): string =>
  iso
    ? new Date(iso).toLocaleString('pt-BR', {
        day: '2-digit',
        month: '2-digit',
        year: 'numeric',
        hour: '2-digit',
        minute: '2-digit',
      })
    : '—';

const ACOES_DO_SUPORTE: Record<string, string> = {
  usuario_inativado_ou_reativado: 'Suporte inativou ou reativou o acesso de uma pessoa',
  acesso_de_usuario_alterado: 'Suporte alterou o tipo de acesso, perfil ou cargo de uma pessoa',
  periodo_contabil_reaberto: 'Suporte reabriu um período contábil',
  periodo_do_rebanho_reaberto: 'Suporte reabriu um período do rebanho',
  alcada_de_contrato_alterada: 'Suporte alterou a alçada de aprovação de contratos',
  lgpd_anonimizacao_agendada: 'Suporte agendou a anonimização de um titular (LGPD)',
  lgpd_titular_anonimizado: 'Suporte anonimizou um titular (LGPD)',
  lgpd_dados_do_titular_exportados: 'Suporte exportou os dados de um titular (LGPD)',
};

const descreverAcao = (acao: string | null): string =>
  (acao && ACOES_DO_SUPORTE[acao]) || 'Suporte executou uma ação na conta';

const descreverFim = (origem: string | null): string =>
  origem === 'expirado' ? 'Acesso encerrado: o prazo acabou' : 'Acesso encerrado pelo suporte';

/**
 * "Acessos do suporte" (SAAS-12): quando a equipe do fornecedor entrou na conta desta empresa, por quê
 * e até quando. Vem de `listar_acessos_suporte()`, que só devolve a própria empresa e exige permissão
 * de ver a auditoria.
 */
export const SupportAccessTab: React.FC = () => {
  const { activeTenantId } = useTenantCore();
  const { data, isLoading, isError, refetch } = useQuery<AcessoSuporteLinha[]>({
    queryKey: ['acessos-suporte', activeTenantId],
    queryFn: async () => {
      const { data: linhas, error } = await supabase.rpc('listar_acessos_suporte');
      if (error) {
        throw error;
      }
      return (linhas ?? []) as AcessoSuporteLinha[];
    },
  });

  if (isLoading) {
    return <p style={{ padding: '24px', color: 'hsl(var(--text-muted))' }}>Carregando…</p>;
  }

  if (isError) {
    return (
      <EmptyState
        icon={ShieldAlert}
        title="Não foi possível carregar os acessos do suporte"
        description="Tente novamente em instantes."
        actionLabel="Tentar de novo"
        onAction={() => void refetch()}
      />
    );
  }

  if (!data || data.length === 0) {
    return (
      <EmptyState
        icon={ShieldAlert}
        title="Nenhum acesso do suporte"
        description="Quando a equipe do Tauze entrar na conta da sua empresa, o motivo e o horário aparecem aqui."
      />
    );
  }

  return (
    <div
      className="tauze-table-container"
      style={{ display: 'flex', flexDirection: 'column', gap: '10px', padding: '8px 0' }}
    >
      <p style={{ margin: 0, fontSize: '13px', color: 'hsl(var(--text-muted))' }}>
        Registro de quando o suporte do Tauze entrou na conta desta empresa e das ações sensíveis
        que fez nela: verificação em duas etapas, acesso de pessoas, períodos reabertos, alçada e
        dados pessoais (LGPD). As demais alterações desse período aparecem na auditoria com o aviso
        “[suporte]”.
      </p>
      {data.map((linha) => (
        <div
          key={linha.id}
          style={{
            border: '1px solid hsl(var(--border))',
            borderRadius: '12px',
            padding: '12px 16px',
            background: 'hsl(var(--bg-card))',
          }}
        >
          <div style={{ fontSize: '12px', color: 'hsl(var(--text-muted))', fontWeight: 700 }}>
            {formatarDataHora(linha.created_at)}
          </div>
          {linha.tipo === 'inicio' ? (
            <>
              <div style={{ fontWeight: 700, marginTop: '4px' }}>
                Suporte entrou na conta
                {linha.expira_em ? ` — acesso até ${formatarDataHora(linha.expira_em)}` : ''}
              </div>
              <div style={{ marginTop: '4px', fontSize: '13px' }}>
                Motivo: {linha.motivo || 'não informado'}
              </div>
            </>
          ) : linha.tipo === 'mfa' ? (
            <div style={{ fontWeight: 700, marginTop: '4px' }}>
              Suporte redefiniu a verificação em duas etapas de {linha.detalhe || 'um usuário'}
            </div>
          ) : linha.tipo === 'acao' ? (
            <>
              <div style={{ fontWeight: 700, marginTop: '4px' }}>
                {descreverAcao(linha.detalhe)}
              </div>
              <div style={{ marginTop: '4px', fontSize: '13px' }}>
                Motivo do acesso: {linha.motivo || 'não informado'}
              </div>
            </>
          ) : (
            <div style={{ fontWeight: 700, marginTop: '4px' }}>{descreverFim(linha.origem)}</div>
          )}
        </div>
      ))}
    </div>
  );
};
