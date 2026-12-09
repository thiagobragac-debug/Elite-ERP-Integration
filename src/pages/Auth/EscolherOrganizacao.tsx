import React, { useEffect, useState } from 'react';
import { Building2, Loader2, LogOut } from 'lucide-react';
import { useNavigate } from 'react-router-dom';
import { supabase } from '../../lib/supabase';
import { useAuth } from '../../contexts/AuthContext';
import { CHAVE_ORGANIZACAO_ESCOLHIDA } from '../../components/Guards/ContaGuard';

// Quem tem o mesmo e-mail em mais de uma organização (contador, veterinário, consultor) escolhe qual
// abrir. A escolha vale para todos os aparelhos até trocar de novo.

interface Organizacao {
  tenant_id: string;
  nome: string;
  role: string;
  atual: boolean;
}

const rotuloPapel = (papel: string) =>
  ['ADMIN', 'ADMINISTRADOR'].includes(papel.toUpperCase()) ? 'Administrador' : 'Usuário';

export const EscolherOrganizacao: React.FC = () => {
  const { user, logout } = useAuth();
  const navigate = useNavigate();
  const [lista, setLista] = useState<Organizacao[] | null>(null);
  const [erro, setErro] = useState<string | null>(null);
  const [abrindo, setAbrindo] = useState<string | null>(null);

  useEffect(() => {
    let vivo = true;
    void supabase.rpc('minhas_organizacoes').then(({ data, error }) => {
      if (!vivo) {
        return;
      }
      if (error) {
        setErro('Não foi possível carregar as suas organizações. Tente de novo.');
        setLista([]);
        return;
      }
      setLista((data as Organizacao[]) ?? []);
    });
    return () => {
      vivo = false;
    };
  }, []);

  const abrir = async (org: Organizacao) => {
    if (!user) {
      return;
    }
    setAbrindo(org.tenant_id);
    setErro(null);
    if (!org.atual) {
      const { error } = await supabase.rpc('trocar_organizacao', { p_tenant: org.tenant_id });
      if (error) {
        setErro(error.message || 'Não foi possível abrir essa organização.');
        setAbrindo(null);
        return;
      }
    }
    sessionStorage.setItem(CHAVE_ORGANIZACAO_ESCOLHIDA, user.id);
    // Recarrega tudo: dados, permissões e fazendas dependem da organização aberta.
    window.location.assign('/');
  };

  return (
    <div
      style={{
        minHeight: '100vh',
        display: 'grid',
        placeItems: 'center',
        background: '#f1f5f9',
        padding: 16,
      }}
    >
      <div
        style={{
          width: '100%',
          maxWidth: 440,
          background: '#fff',
          borderRadius: 16,
          padding: 28,
          boxShadow: '0 10px 30px rgba(15,23,42,.08)',
          display: 'grid',
          gap: 14,
        }}
      >
        <h1 style={{ margin: 0, fontSize: 20, color: '#0f172a' }}>
          Qual organização você quer abrir?
        </h1>
        <p style={{ margin: 0, color: '#64748b', fontSize: 14 }}>
          O seu e-mail tem acesso a mais de uma. Você pode trocar depois em Meu Perfil.
        </p>
        {lista === null && (
          <div style={{ display: 'flex', gap: 8, alignItems: 'center', color: '#64748b' }}>
            <Loader2 size={16} className="animate-spin" /> Carregando…
          </div>
        )}
        {lista?.map((o) => (
          <button
            key={o.tenant_id}
            type="button"
            onClick={() => void abrir(o)}
            disabled={abrindo !== null}
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: 12,
              padding: '14px 16px',
              borderRadius: 12,
              border: o.atual ? '2px solid #16a34a' : '1px solid #cbd5e1',
              background: '#fff',
              cursor: abrindo ? 'wait' : 'pointer',
              textAlign: 'left',
            }}
          >
            <Building2 size={20} color="#16a34a" />
            <span style={{ flex: 1 }}>
              <strong style={{ display: 'block', color: '#0f172a' }}>{o.nome}</strong>
              <span style={{ fontSize: 12, color: '#64748b' }}>
                {rotuloPapel(o.role)}
                {o.atual ? ' · aberta por último' : ''}
              </span>
            </span>
            {abrindo === o.tenant_id && <Loader2 size={16} className="animate-spin" />}
          </button>
        ))}
        {lista && lista.length === 0 && !erro && (
          <p style={{ margin: 0, color: '#64748b', fontSize: 14 }}>
            Nenhuma organização ativa para este e-mail.
          </p>
        )}
        {erro && (
          <div role="alert" style={{ color: '#b91c1c', fontSize: 13, fontWeight: 600 }}>
            {erro}
          </div>
        )}
        <button
          type="button"
          onClick={async () => {
            await logout();
            navigate('/login', { replace: true });
          }}
          style={{
            display: 'inline-flex',
            gap: 6,
            alignItems: 'center',
            justifySelf: 'center',
            background: 'none',
            border: 'none',
            color: '#64748b',
            cursor: 'pointer',
            fontSize: 13,
          }}
        >
          <LogOut size={14} /> Sair
        </button>
      </div>
    </div>
  );
};
