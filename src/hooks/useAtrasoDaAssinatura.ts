import { useEffect, useState } from 'react';
import { supabase } from '../lib/supabase';

/** Dias de atraso a partir de um vencimento 'AAAA-MM-DD', pelo calendário (sem fuso). */
export function diasDeAtraso(vencimento: string, hoje: Date = new Date()): number {
  const [a, m, d] = vencimento.split('-').map(Number);
  const venc = Date.UTC(a, m - 1, d);
  const agora = Date.UTC(hoje.getFullYear(), hoje.getMonth(), hoje.getDate());
  return Math.max(0, Math.round((agora - venc) / 86400000));
}

/**
 * Dias de atraso da mensalidade mais antiga em aberto do cliente (mesma regra do servidor,
 * `fn_tenant_dias_em_atraso`: só mensalidade e cobrança avulsa; troca de plano e add-on não contam).
 * `null` = em dia. `ativo` evita a consulta quando não há por que mostrar nada.
 */
export function useAtrasoDaAssinatura(tenantId: string | undefined, ativo: boolean): number | null {
  const [dias, setDias] = useState<number | null>(null);

  useEffect(() => {
    if (!tenantId || !ativo) {
      return;
    }
    let cancelado = false;
    const hoje = new Date();
    const iso = `${hoje.getFullYear()}-${String(hoje.getMonth() + 1).padStart(2, '0')}-${String(hoje.getDate()).padStart(2, '0')}`;
    void (async () => {
      const { data, error } = await supabase
        .from('saas_invoices')
        .select('due_date')
        .eq('tenant_id', tenantId)
        .in('kind', ['assinatura', 'manual'])
        .in('status', ['pendente', 'atrasado'])
        .lt('due_date', iso)
        .order('due_date', { ascending: true })
        .limit(1);
      if (cancelado) {
        return;
      }
      const venc =
        !error && data && data.length > 0 ? (data[0] as { due_date: string }).due_date : null;
      setDias(venc ? diasDeAtraso(venc, hoje) : null);
    })();
    return () => {
      cancelado = true;
    };
  }, [tenantId, ativo]);

  return tenantId && ativo ? dias : null;
}
