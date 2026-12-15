import React, { useEffect, useState } from 'react';
import { Warehouse } from 'lucide-react';
import { supabase } from '../../../lib/supabase';
import {
  lerUsoDoEstoque,
  linhasDeUso,
  temLimite,
  type LinhaDeUso,
  type UsoDoEstoque,
} from '../../../utils/usoDoEstoque';

// PCT-02 · EST-26 — uso × limite de depósitos e produtos do plano, com aviso a partir de 90%.
// Os números e a regra do aviso vêm de fn_saas_uso_estoque; o bloqueio do novo cadastro é feito por gatilho no banco.

const COR: Record<LinhaDeUso['situacao'], string> = {
  ok: 'bg-emerald-500',
  aviso: 'bg-amber-500',
  cheio: 'bg-red-500',
  ilimitado: 'bg-slate-400',
};

export const UsoDoEstoqueCard: React.FC<{ tenantId: string }> = ({ tenantId }) => {
  const [uso, setUso] = useState<UsoDoEstoque | null>(null);

  useEffect(() => {
    let vivo = true;
    void (async () => {
      const { data, error } = await supabase.rpc('fn_saas_uso_estoque', { p_tenant: tenantId });
      if (!vivo || error) {
        return;
      }
      setUso(lerUsoDoEstoque(data));
    })();
    return () => {
      vivo = false;
    };
  }, [tenantId]);

  if (!uso || !temLimite(uso)) {
    return null;
  }
  const linhas = linhasDeUso(uso);
  const alerta = linhas.some((l) => l.situacao === 'aviso' || l.situacao === 'cheio');

  return (
    <section
      aria-label="Uso do Estoque no plano"
      className="bg-surface border border-border rounded-2xl p-6 space-y-4"
    >
      <div className="flex items-center gap-3">
        <Warehouse size={20} className="text-primary" aria-hidden />
        <div>
          <h3 className="text-sm font-black uppercase tracking-wider text-text-main">
            Estoque no seu plano
          </h3>
          <p className="text-xs text-text-muted">
            {alerta
              ? 'Você está perto do limite. O que já existe continua funcionando; só o novo cadastro é bloqueado.'
              : 'Quanto do seu plano você já usa.'}
          </p>
        </div>
      </div>
      <ul className="space-y-3">
        {linhas.map((l) => (
          <li key={l.chave}>
            <div className="flex justify-between text-xs font-bold text-text-main mb-1">
              <span>{l.titulo}</span>
              <span className="text-text-muted font-medium">{l.texto}</span>
            </div>
            {l.situacao !== 'ilimitado' && (
              <div
                role="progressbar"
                aria-label={l.titulo}
                aria-valuenow={l.percentual}
                aria-valuemin={0}
                aria-valuemax={100}
                className="h-2 rounded-full bg-border overflow-hidden"
              >
                <div
                  className={`h-full ${COR[l.situacao]}`}
                  style={{ width: `${l.percentual}%` }}
                />
              </div>
            )}
          </li>
        ))}
      </ul>
    </section>
  );
};
