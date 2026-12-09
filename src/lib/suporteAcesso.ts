import { supabase } from './supabase';
import {
  gravarAcessoSuporte,
  lerAcessoSuporte,
  limparAcessoSuporte,
  type AcessoSuporte,
} from '../utils/suporteAcesso';

/**
 * Pede ao servidor para abrir o acesso do suporte à conta do cliente. O servidor confere que quem chama é
 * super admin, exige o motivo, grava a trilha e devolve o prazo. Só depois o acesso é guardado no navegador.
 */
export async function iniciarAcessoSuporte(
  tenantId: string,
  motivo: string
): Promise<AcessoSuporte> {
  const { data, error } = await supabase.rpc('fn_suporte_iniciar_acesso', {
    p_tenant_id: tenantId,
    p_motivo: motivo.trim(),
  });
  if (error) {
    throw error;
  }
  const r = data as { tenant_nome?: string; inicio: string; expira_em: string };
  const acesso: AcessoSuporte = {
    tenantId,
    tenantNome: r.tenant_nome ?? '',
    inicio: r.inicio,
    expiraEm: r.expira_em,
  };
  gravarAcessoSuporte(acesso);
  return acesso;
}

/**
 * Sai do modo suporte: registra o fim no servidor e limpa o navegador. Se o registro falhar (rede), o
 * acesso é limpo do mesmo jeito: sair nunca pode travar.
 */
export async function encerrarAcessoSuporte(
  origem: 'manual' | 'expirado' = 'manual'
): Promise<void> {
  const acesso = lerAcessoSuporte();
  limparAcessoSuporte();
  if (!acesso) return;
  try {
    await supabase.rpc('fn_suporte_encerrar_acesso', {
      p_tenant_id: acesso.tenantId,
      p_origem: origem,
    });
  } catch (e) {
    console.warn('[suporte] não foi possível registrar o fim do acesso', e);
  }
}

/** Quanto esperar o servidor registrar o fim antes de sair do mesmo jeito. */
export const ESPERA_MAXIMA_SAIDA_MS = 3000;

/**
 * Sai do modo suporte e volta ao painel do dono. A saída não depende do servidor: o acesso já foi limpo
 * do navegador e, se o registro demorar mais que a espera máxima, a página sai assim mesmo.
 */
export async function sairDoModoSuporte(origem: 'manual' | 'expirado' = 'manual'): Promise<void> {
  await Promise.race([
    encerrarAcessoSuporte(origem),
    new Promise<void>((resolve) => {
      setTimeout(resolve, ESPERA_MAXIMA_SAIDA_MS);
    }),
  ]);
  window.location.replace('/saas/tenants');
}
