import React, { useEffect, useState } from 'react';
import { AlertTriangle } from 'lucide-react';
import { supabase } from '../../../../lib/supabase';

interface EventoSemFatura {
  id: string;
  gateway: string;
  event_id: string;
  received_at: string;
  payload: Record<string, any> | null;
}

/** Resumo legível do que o gateway avisou (ids do pagamento, valor e cliente), sem expor o corpo inteiro. */
function resumir(e: EventoSemFatura) {
  const p = e.payload ?? {};
  const pagamento = p.payment ?? p.data ?? {};
  const valor =
    pagamento.value ?? (typeof pagamento.amount === 'number' ? pagamento.amount / 100 : null);
  return {
    pagamento: String(pagamento.id ?? '—'),
    valor: typeof valor === 'number' ? `R$ ${valor.toFixed(2).replace('.', ',')}` : '—',
    cliente: String(pagamento.customer?.id ?? pagamento.customer ?? '—'),
  };
}

/**
 * Pagamentos que os gateways avisaram e o sistema não conseguiu ligar a nenhuma fatura (ex.: CPF/CNPJ diferente
 * do cadastro). Quem paga fica devedor até alguém conferir: aqui o dono vê a lista e dá baixa na fatura certa.
 * Só o administrador da plataforma consegue ler esta tabela (política no banco).
 */
export const PagamentosNaoReconhecidos: React.FC = () => {
  const [eventos, setEventos] = useState<EventoSemFatura[]>([]);

  useEffect(() => {
    let ativo = true;
    (async () => {
      const { data, error } = await supabase
        .from('saas_webhook_events')
        .select('id, gateway, event_id, received_at, payload')
        .eq('tipo', 'pago')
        .eq('resultado', 'sem_correspondencia')
        .order('received_at', { ascending: false })
        .limit(20);
      if (ativo && !error) setEventos((data as EventoSemFatura[]) ?? []);
    })();
    return () => {
      ativo = false;
    };
  }, []);

  if (eventos.length === 0) return null;

  return (
    <div
      style={{
        marginBottom: 16,
        padding: 16,
        borderRadius: 12,
        background: 'rgba(245,158,11,0.08)',
        border: '1px solid rgba(245,158,11,0.35)',
      }}
    >
      <div
        style={{
          display: 'flex',
          alignItems: 'center',
          gap: 8,
          marginBottom: 8,
          fontWeight: 700,
          fontSize: 13,
        }}
      >
        <AlertTriangle size={16} color="#f59e0b" />
        Pagamentos recebidos que não bateram com nenhuma fatura ({eventos.length})
      </div>
      <p style={{ margin: '0 0 8px', fontSize: 12, color: 'hsl(var(--text-secondary))' }}>
        O gateway avisou o pagamento, mas não achamos a fatura. Confira o cliente no painel do
        gateway e, se for de uma fazenda, dê baixa na fatura dela (botão de pagamento na tabela
        abaixo).
      </p>
      <div style={{ display: 'grid', gap: 4, fontSize: 12 }}>
        {eventos.map((e) => {
          const r = resumir(e);
          return (
            <div key={e.id} style={{ display: 'flex', gap: 12, flexWrap: 'wrap' }}>
              <span>{new Date(e.received_at).toLocaleString('pt-BR')}</span>
              <strong style={{ textTransform: 'capitalize' }}>{e.gateway}</strong>
              <span>{r.valor}</span>
              <span>pagamento {r.pagamento}</span>
              <span>cliente {r.cliente}</span>
            </div>
          );
        })}
      </div>
    </div>
  );
};
