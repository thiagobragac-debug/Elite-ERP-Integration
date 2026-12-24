import '../../../components/Billing/cobranca.css';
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
  ok: '#059669',
  aviso: '#d97706',
  cheio: '#dc2626',
  ilimitado: '#94a3b8',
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
    <section aria-label="Uso do Estoque no plano" className="uso-plano">
      <div className="uso-plano-topo">
        <Warehouse size={20} aria-hidden />
        <div>
          <h3>Estoque no seu plano</h3>
          <p>
            {alerta
              ? 'Você está perto do limite. O que já existe continua funcionando; só o novo cadastro é bloqueado.'
              : 'Quanto do seu plano você já usa.'}
          </p>
        </div>
      </div>
      <ul>
        {linhas.map((l) => (
          <li key={l.chave}>
            <div className="uso-plano-linha">
              <span>{l.titulo}</span>
              <span>{l.texto}</span>
            </div>
            {l.situacao !== 'ilimitado' && (
              <div
                role="progressbar"
                aria-label={l.titulo}
                aria-valuenow={l.percentual}
                aria-valuemin={0}
                aria-valuemax={100}
                className="uso-plano-barra"
              >
                <div style={{ width: `${l.percentual}%`, background: COR[l.situacao] }} />
              </div>
            )}
          </li>
        ))}
      </ul>
    </section>
  );
};
