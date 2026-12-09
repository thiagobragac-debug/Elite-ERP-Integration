import React, { useEffect, useRef, useState } from 'react';
import { Copy, Loader2 } from 'lucide-react';
import { supabase } from '../../lib/supabase';
import { useAuth } from '../../contexts/AuthContext';
import { CodigosRecuperacao } from './CodigosRecuperacao';

// Cadastro do aplicativo autenticador (QR → código de 6 dígitos → códigos de recuperação).
// Usado na tela de cadastro obrigatório (/mfa-enroll) e em Meu Perfil › Segurança.

interface Props {
  onConcluido: () => void;
  onCancelar?: () => void;
}

type Passo = 'iniciando' | 'qr' | 'codigos';

const campoCodigo: React.CSSProperties = {
  width: '100%',
  boxSizing: 'border-box',
  padding: '14px 12px',
  borderRadius: 12,
  border: '2px solid rgba(127,127,127,.35)',
  background: 'rgba(127,127,127,.1)',
  color: 'inherit',
  fontSize: 26,
  fontWeight: 800,
  letterSpacing: '0.4em',
  textAlign: 'center',
};

export const AtivarMfa: React.FC<Props> = ({ onConcluido, onCancelar }) => {
  const { user, setAal } = useAuth();
  const [passo, setPasso] = useState<Passo>('iniciando');
  const [qr, setQr] = useState('');
  const [segredo, setSegredo] = useState('');
  const [fatorId, setFatorId] = useState('');
  const [codigo, setCodigo] = useState('');
  const [codigos, setCodigos] = useState<string[]>([]);
  const [erro, setErro] = useState<string | null>(null);
  const [ocupado, setOcupado] = useState(false);
  const iniciou = useRef(false);

  const iniciar = async () => {
    setOcupado(true);
    setErro(null);
    try {
      // Limpa tentativas antigas que ficaram pela metade (nome repetido trava o cadastro).
      const { data: fatores } = await supabase.auth.mfa.listFactors();
      for (const f of fatores?.all ?? []) {
        if ((f.status as string) === 'unverified') {
          await supabase.auth.mfa.unenroll({ factorId: f.id });
        }
      }
      const { data, error } = await supabase.auth.mfa.enroll({
        factorType: 'totp',
        issuer: 'Tauze ERP',
        friendlyName: `${user?.email || 'Conta'} (${new Date().toLocaleString('pt-BR')})`,
      });
      if (error) {
        throw error;
      }
      setFatorId(data.id);
      setQr(data.totp.qr_code);
      setSegredo(data.totp.secret);
      setPasso('qr');
    } catch (e: any) {
      setErro(e?.message || 'Não foi possível iniciar o cadastro. Tente de novo.');
    } finally {
      setOcupado(false);
    }
  };

  useEffect(() => {
    if (iniciou.current) {
      return;
    }
    iniciou.current = true;
    void iniciar();
    // eslint-disable-next-line react-hooks/exhaustive-deps -- roda uma vez ao abrir
  }, []);

  const confirmar = async () => {
    if (codigo.length !== 6 || !fatorId) {
      return;
    }
    setOcupado(true);
    setErro(null);
    try {
      const { data: desafio, error: e1 } = await supabase.auth.mfa.challenge({ factorId: fatorId });
      if (e1) {
        throw e1;
      }
      const { error: e2 } = await supabase.auth.mfa.verify({
        factorId: fatorId,
        challengeId: desafio.id,
        code: codigo,
      });
      if (e2) {
        throw e2;
      }
      setAal('aal2');
      const { data: gerados, error: e3 } = await supabase.rpc('mfa_gerar_codigos_recuperacao');
      if (e3) {
        throw e3;
      }
      setCodigos((gerados as string[]) ?? []);
      setPasso('codigos');
    } catch (e: any) {
      setErro(
        /invalid|expired/i.test(e?.message ?? '')
          ? 'Código incorreto ou vencido. Confira se o horário do celular está certo e use o código mais recente.'
          : e?.message || 'Não foi possível confirmar o código.'
      );
    } finally {
      setOcupado(false);
    }
  };

  if (passo === 'codigos') {
    return (
      <div style={{ display: 'grid', gap: 12 }}>
        <h3 style={{ margin: 0 }}>Verificação em duas etapas ativada</h3>
        <CodigosRecuperacao
          codigos={codigos}
          rotuloConfirmar="Concluir"
          onConfirmar={onConcluido}
        />
      </div>
    );
  }

  return (
    <div style={{ display: 'grid', gap: 14, textAlign: 'left' }}>
      {passo === 'iniciando' && !erro && (
        <div style={{ display: 'flex', gap: 8, alignItems: 'center' }}>
          <Loader2 size={18} className="animate-spin" /> Preparando…
        </div>
      )}
      {passo === 'qr' && (
        <>
          <p style={{ margin: 0, fontSize: 14, lineHeight: 1.5 }}>
            1. No celular, abra o Google Authenticator, Microsoft Authenticator ou Authy e leia o QR
            Code abaixo.
          </p>
          <div
            style={{
              background: '#fff',
              padding: 12,
              borderRadius: 14,
              width: 'fit-content',
              margin: '0 auto',
            }}
          >
            <img src={qr} alt="QR Code para cadastrar o aplicativo" width={176} height={176} />
          </div>
          <details style={{ fontSize: 13 }}>
            <summary style={{ cursor: 'pointer' }}>Não consegue ler o QR Code?</summary>
            <div style={{ display: 'flex', gap: 8, alignItems: 'center', marginTop: 8 }}>
              <code style={{ wordBreak: 'break-all' }}>{segredo}</code>
              <button
                type="button"
                title="Copiar"
                onClick={() => void navigator.clipboard.writeText(segredo)}
                style={{ background: 'none', border: 'none', color: 'inherit', cursor: 'pointer' }}
              >
                <Copy size={14} />
              </button>
            </div>
          </details>
          <p style={{ margin: 0, fontSize: 14, lineHeight: 1.5 }}>
            2. Digite aqui o código de 6 números que o aplicativo mostrar.
          </p>
          <input
            inputMode="numeric"
            autoComplete="one-time-code"
            maxLength={6}
            placeholder="000000"
            aria-label="Código de 6 dígitos do aplicativo"
            value={codigo}
            onChange={(e) => setCodigo(e.target.value.replace(/\D/g, ''))}
            onKeyDown={(e) => e.key === 'Enter' && void confirmar()}
            style={campoCodigo}
          />
        </>
      )}
      {erro && (
        <div role="alert" style={{ color: '#ef4444', fontSize: 13, fontWeight: 600 }}>
          {erro}
        </div>
      )}
      <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
        {passo === 'qr' ? (
          <button
            type="button"
            onClick={() => void confirmar()}
            disabled={ocupado || codigo.length !== 6}
            style={{
              flex: 1,
              padding: '12px 16px',
              borderRadius: 12,
              border: 'none',
              background: '#16a34a',
              color: '#fff',
              fontWeight: 800,
              cursor: ocupado || codigo.length !== 6 ? 'not-allowed' : 'pointer',
              opacity: ocupado || codigo.length !== 6 ? 0.5 : 1,
            }}
          >
            {ocupado ? 'Confirmando…' : 'Confirmar e ativar'}
          </button>
        ) : (
          erro && (
            <button type="button" onClick={() => void iniciar()} disabled={ocupado}>
              Tentar de novo
            </button>
          )
        )}
        {onCancelar && (
          <button
            type="button"
            onClick={onCancelar}
            disabled={ocupado}
            style={{
              padding: '12px 16px',
              borderRadius: 12,
              border: '1px solid rgba(127,127,127,.4)',
              background: 'transparent',
              color: 'inherit',
              fontWeight: 700,
              cursor: 'pointer',
            }}
          >
            Cancelar
          </button>
        )}
      </div>
    </div>
  );
};
