import { useCallback, useEffect, useState, useSyncExternalStore } from 'react';
import { useLocation } from 'react-router-dom';
import { notifyManager, useQueryClient, type Query } from '@tanstack/react-query';
import { AlertTriangle } from 'lucide-react';
import { esquecerLeituras, useLeituraComFalha } from '../../lib/conexao';

const semPermissao = (erro: unknown) =>
  (erro as { code?: string } | null)?.code === '42501' ||
  /permission denied/i.test(String((erro as { message?: string } | null)?.message ?? ''));

/** Leitura em uso na tela que não chegou: deu erro, ou parou à espera de sinal. */
function naoCarregou(q: Query): boolean {
  // `meta.semAviso`: leitura de apoio (barras dos cartões), que não muda lista nem total
  if (q.getObserversCount() === 0 || q.meta?.semAviso) {
    return false;
  }
  const { status, fetchStatus, error, data } = q.state;
  if (status === 'error') {
    return !semPermissao(error);
  }
  if (status === 'pending') {
    return fetchStatus === 'paused';
  }
  // os relatórios devolvem o erro junto do resultado, em vez de lançar
  return q.queryKey[0] === 'report' && !!(data as { error?: unknown } | undefined)?.error;
}

/**
 * Um aviso só, para todas as telas. Sem ele, a leitura que falha vira lista vazia e a tela afirma
 * "Nenhum lote ativo" ou "Nenhum depósito cadastrado" para quem tem lotes e depósitos.
 */
export function AvisoDeLeitura() {
  const cliente = useQueryClient();
  const assinar = useCallback(
    (avisar: () => void) => cliente.getQueryCache().subscribe(notifyManager.batchCalls(avisar)),
    [cliente]
  );
  const estado = useSyncExternalStore(assinar, () => {
    const falhas = cliente.getQueryCache().getAll().filter(naoCarregou);
    if (falhas.length === 0) {
      return 'nada';
    }
    return falhas.some((q) => q.state.fetchStatus === 'fetching') ? 'tentando' : 'falhou';
  });

  const leituraComFalha = useLeituraComFalha();
  const { pathname } = useLocation();
  const [tentouEm, setTentouEm] = useState<string | null>(null);
  useEffect(() => esquecerLeituras, [pathname]);

  const tentar = async () => {
    if (tentouEm === pathname) {
      window.location.reload();
      return;
    }
    await cliente.refetchQueries({ type: 'active' });
    // tela que lê por conta própria só volta recarregando
    setTentouEm(pathname);
  };

  if (estado === 'nada' && !leituraComFalha) {
    return null;
  }
  return (
    <div
      role="alert"
      style={{
        display: 'flex',
        alignItems: 'center',
        flexWrap: 'wrap',
        gap: 12,
        padding: '12px 16px',
        margin: '0 0 24px',
        borderRadius: 12,
        border: '1px solid hsl(var(--border))',
        background: 'hsl(var(--bg-card))',
        color: 'hsl(var(--text-main))',
      }}
    >
      <AlertTriangle size={18} style={{ flexShrink: 0, color: '#d97706' }} />
      <span style={{ flex: '1 1 240px' }}>
        <strong>Parte desta tela não carregou.</strong> Listas vazias e totais zerados podem não ser
        reais. Confira a conexão e tente de novo.
      </span>
      <button
        type="button"
        className="glass-btn"
        disabled={estado === 'tentando'}
        onClick={() => void tentar()}
      >
        {estado === 'tentando'
          ? 'Tentando…'
          : tentouEm === pathname
            ? 'Recarregar a página'
            : 'Tentar de novo'}
      </button>
    </div>
  );
}
