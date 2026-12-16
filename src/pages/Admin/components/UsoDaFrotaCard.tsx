import React, { useEffect, useState } from 'react';
import { Truck } from 'lucide-react';
import { supabase } from '../../../lib/supabase';

// PCT-36c · FRO-24 — uso × limite de máquinas do plano, com aviso a partir de 90%.
// Os números vêm de fn_saas_uso_frota; o bloqueio da nova máquina é feito por gatilho no banco.
// Plano sem limite (0) não mostra o cartão.

interface UsoFrota {
  usados: number;
  limite: number;
}

const numero = (v: unknown): number => {
  const n = Number(v);
  return Number.isFinite(n) && n > 0 ? Math.floor(n) : 0;
};

export function lerUsoDaFrota(dado: unknown): UsoFrota | null {
  if (!dado || typeof dado !== 'object') {
    return null;
  }
  const m = (dado as Record<string, unknown>).maquinas as Record<string, unknown> | undefined;
  if (!m) {
    return null;
  }
  return { usados: numero(m.usados), limite: numero(m.limite) };
}

export const UsoDaFrotaCard: React.FC<{ tenantId: string }> = ({ tenantId }) => {
  const [uso, setUso] = useState<UsoFrota | null>(null);

  useEffect(() => {
    let vivo = true;
    void (async () => {
      const { data, error } = await supabase.rpc(
        'fn_saas_uso_frota' as never,
        {
          p_tenant: tenantId,
        } as never
      );
      if (!vivo || error) {
        return;
      }
      setUso(lerUsoDaFrota(data));
    })();
    return () => {
      vivo = false;
    };
  }, [tenantId]);

  if (!uso || uso.limite <= 0) {
    return null;
  }
  const percentual = Math.min(100, Math.round((uso.usados / uso.limite) * 100));
  const cheio = uso.usados >= uso.limite;
  const aviso = percentual >= 90;

  return (
    <section
      aria-label="Uso da Frota no plano"
      className="bg-surface border border-border rounded-2xl p-6 space-y-4"
    >
      <div className="flex items-center gap-3">
        <Truck size={20} className="text-primary" aria-hidden />
        <div>
          <h3 className="text-sm font-black uppercase tracking-wider text-text-main">
            Frota no seu plano
          </h3>
          <p className="text-xs text-text-muted">
            {cheio
              ? 'Limite atingido. As máquinas já cadastradas continuam funcionando; só uma nova é bloqueada.'
              : aviso
                ? 'Você está perto do limite de máquinas do plano.'
                : 'Quanto do seu plano você já usa.'}
          </p>
        </div>
      </div>
      <div className="flex justify-between text-xs font-bold text-text-main mb-1">
        <span>Máquinas ativas</span>
        <span className="text-text-muted font-medium">
          {uso.usados.toLocaleString('pt-BR')} de {uso.limite.toLocaleString('pt-BR')}
        </span>
      </div>
      <div
        role="progressbar"
        aria-label="Máquinas ativas"
        aria-valuenow={percentual}
        aria-valuemin={0}
        aria-valuemax={100}
        className="h-2 rounded-full bg-border overflow-hidden"
      >
        <div
          className={`h-full ${cheio ? 'bg-red-500' : aviso ? 'bg-amber-500' : 'bg-emerald-500'}`}
          style={{ width: `${percentual}%` }}
        />
      </div>
    </section>
  );
};
