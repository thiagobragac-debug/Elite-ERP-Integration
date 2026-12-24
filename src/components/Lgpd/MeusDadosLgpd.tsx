import React, { useState } from 'react';
import { Download, Trash2 } from 'lucide-react';
import toast from 'react-hot-toast';
import { supabase } from '../../lib/supabase';
import { useAuth } from '../../contexts/AuthContext';
import { mensagemAmigavel } from '../../utils/erros';
import { PRIVACY_CONTACT_EMAIL } from '../../lib/legal';
import { hojeBrasilia } from '../../utils/date';

/** Meu Perfil › Meus dados: o titular baixa os próprios dados e pode eliminar a conta (LGPD art. 18). */
export const MeusDadosLgpd: React.FC = () => {
  const { logout } = useAuth();
  const [baixando, setBaixando] = useState(false);
  const [confirmando, setConfirmando] = useState(false);
  const [texto, setTexto] = useState('');
  const [excluindo, setExcluindo] = useState(false);

  const baixar = async () => {
    setBaixando(true);
    const { data, error } = await supabase.rpc('lgpd_exportar_meus_dados');
    setBaixando(false);
    if (error) {
      toast.error(mensagemAmigavel(error, 'Não foi possível gerar seus dados agora.'));
      return;
    }
    const blob = new Blob([JSON.stringify(data, null, 2)], { type: 'application/json' });
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = `meus-dados-${hojeBrasilia()}.json`;
    a.click();
    URL.revokeObjectURL(url);
  };

  const excluir = async () => {
    setExcluindo(true);
    const { error } = await supabase.rpc('lgpd_excluir_minha_conta');
    if (error) {
      setExcluindo(false);
      toast.error(mensagemAmigavel(error, 'Não foi possível excluir sua conta.'));
      return;
    }
    toast.success('Sua conta foi encerrada.');
    await logout();
  };

  return (
    <section className="seg-bloco">
      <h4>Meus dados (LGPD)</h4>
      <p className="seg-sub" style={{ marginBottom: 12 }}>
        Você pode baixar uma cópia dos seus dados pessoais ou pedir a eliminação da sua conta.
        {PRIVACY_CONTACT_EMAIL ? ` Dúvidas: ${PRIVACY_CONTACT_EMAIL}.` : ''}
      </p>
      <div className="seg-linha">
        <button type="button" className="seg-sec" onClick={() => void baixar()} disabled={baixando}>
          <Download size={14} /> {baixando ? 'Gerando…' : 'Baixar meus dados'}
        </button>
        {!confirmando && (
          <button type="button" className="seg-sec" onClick={() => setConfirmando(true)}>
            <Trash2 size={14} /> Excluir minha conta
          </button>
        )}
      </div>
      {confirmando && (
        <div className="seg-form" style={{ marginTop: 12 }}>
          <p>
            Isso remove seu acesso e anonimiza seu cadastro. Não pode ser desfeito. Se você for o
            único administrador da organização, a exclusão é recusada. Digite{' '}
            <strong>Excluir</strong> para confirmar.
          </p>
          <input
            value={texto}
            onChange={(e) => setTexto(e.target.value)}
            aria-label="Confirmação"
          />
          <div className="seg-linha">
            <button
              type="button"
              className="seg-sec"
              disabled={texto.trim().toUpperCase() !== 'EXCLUIR' || excluindo}
              onClick={() => void excluir()}
            >
              {excluindo ? 'Excluindo…' : 'Confirmar exclusão'}
            </button>
            <button
              type="button"
              className="seg-sec"
              onClick={() => {
                setConfirmando(false);
                setTexto('');
              }}
            >
              Cancelar
            </button>
          </div>
        </div>
      )}
    </section>
  );
};
