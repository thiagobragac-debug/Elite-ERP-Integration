import React, { useState } from 'react';
import { WifiOff, CheckCircle2, AlertTriangle } from 'lucide-react';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { prepararParaCampo, type ItemPreparado } from '../../lib/modoCampo';

/** Baixa, com sinal, o que as tarefas de campo precisam para abrir sem sinal (UX-03). */
export const PrepararParaCampo: React.FC = () => {
  const { activeTenantId, activeFarmId, isGlobalMode, applyFarmFilter } = useFarmFilter();
  const [trabalhando, setTrabalhando] = useState(false);
  const [itens, setItens] = useState<ItemPreparado[] | null>(null);
  const [feitoEm, setFeitoEm] = useState<string | null>(null);

  if (!activeTenantId) {
    return null;
  }

  const preparar = async () => {
    setTrabalhando(true);
    try {
      setItens(
        await prepararParaCampo({
          tenantId: activeTenantId,
          farmId: activeFarmId,
          isGlobalMode,
          applyFarmFilter,
        })
      );
      setFeitoEm(new Date().toLocaleString('pt-BR', { hour: '2-digit', minute: '2-digit' }));
    } finally {
      setTrabalhando(false);
    }
  };

  const falhas = itens?.filter((i) => !i.ok) ?? [];

  return (
    <div className="preparar-campo">
      <button
        type="button"
        onClick={preparar}
        disabled={trabalhando || (typeof navigator !== 'undefined' && !navigator.onLine)}
        title="Baixa os dados de pesagem, sanidade, trato e abastecimento para usar sem sinal"
        style={{
          width: '100%',
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'center',
          gap: 8,
          padding: '8px 12px',
          borderRadius: 10,
          border: '1px solid hsl(var(--border))',
          background: 'transparent',
          // o menu lateral é escuro nos dois temas
          color: '#f8fafc',
          fontSize: 12,
          fontWeight: 700,
          cursor: trabalhando ? 'wait' : 'pointer',
        }}
      >
        <WifiOff size={14} />
        {trabalhando ? 'Baixando dados…' : 'Preparar para o campo'}
      </button>
      {itens && (
        <div style={{ marginTop: 8, fontSize: 11 }} role="status">
          <div style={{ display: 'flex', alignItems: 'center', gap: 6, fontWeight: 700 }}>
            {falhas.length === 0 ? (
              <CheckCircle2 size={14} color="hsl(142 76% 45%)" />
            ) : (
              <AlertTriangle size={14} color="#f59e0b" />
            )}
            {falhas.length === 0
              ? `Pronto às ${feitoEm}: ${itens.length} listas neste aparelho.`
              : `${itens.length - falhas.length} de ${itens.length} listas salvas às ${feitoEm}.`}
          </div>
          {falhas.map((f) => (
            <div key={`${f.tarefa}-${f.lista}`} style={{ color: '#f59e0b' }}>
              Não baixou: {f.tarefa} · {f.lista}
            </div>
          ))}
        </div>
      )}
    </div>
  );
};
