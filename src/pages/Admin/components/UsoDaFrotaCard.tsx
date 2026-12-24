import '../../../components/Billing/cobranca.css';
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

function lerUsoDaFrota(dado: unknown): UsoFrota | null {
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
    <section aria-label="Uso da Frota no plano" className="uso-plano">
      <div className="uso-plano-topo">
        <Truck size={20} aria-hidden />
        <div>
          <h3>Frota no seu plano</h3>
          <p>
            {cheio
              ? 'Limite atingido. As máquinas já cadastradas continuam funcionando; só uma nova é bloqueada.'
              : aviso
                ? 'Você está perto do limite de máquinas do plano.'
                : 'Quanto do seu plano você já usa.'}
          </p>
        </div>
      </div>
      <div className="uso-plano-linha">
        <span>Máquinas ativas</span>
        <span>
          {uso.usados.toLocaleString('pt-BR')} de {uso.limite.toLocaleString('pt-BR')}
        </span>
      </div>
      <div
        role="progressbar"
        aria-label="Máquinas ativas"
        aria-valuenow={percentual}
        aria-valuemin={0}
        aria-valuemax={100}
        className="uso-plano-barra"
      >
        <div
          style={{
            width: `${percentual}%`,
            background: cheio ? '#dc2626' : aviso ? '#d97706' : '#059669',
          }}
        />
      </div>
    </section>
  );
};
