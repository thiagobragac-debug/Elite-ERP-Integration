import React, { useState } from 'react';
import QRCode from 'qrcode';
import toast from 'react-hot-toast';

/** Link da tela de campo já com a máquina escolhida (a câmera do celular abre o link). */
export const linkCampoDaMaquina = (origem: string, maquinaId: string): string =>
  `${origem}/frota/campo?maquina=${encodeURIComponent(maquinaId)}`;

/** Etiqueta com QR da máquina: imprime para colar no painel; ao ler, o celular abre a tela de campo. */
export const MachineQrLabel: React.FC<{ maquinaId: string; nome: string }> = ({
  maquinaId,
  nome,
}) => {
  const [gerando, setGerando] = useState(false);

  const imprimir = async () => {
    setGerando(true);
    try {
      const img = await QRCode.toDataURL(linkCampoDaMaquina(window.location.origin, maquinaId), {
        width: 360,
        margin: 2,
      });
      const w = window.open('', '_blank', 'width=420,height=560');
      if (!w) {
        toast.error('O navegador bloqueou a janela de impressão.');
        return;
      }
      const titulo = nome.replace(/[<>&"]/g, (c) => `&#${c.charCodeAt(0)};`);
      w.document.write(
        `<html><head><title>Etiqueta ${titulo}</title></head><body style="font-family:sans-serif;text-align:center">` +
          `<h2>${titulo}</h2><img src="${img}" width="320" height="320" alt="QR da máquina"/>` +
          `<p>Leia com a câmera para abastecer ou apontar horas.</p></body></html>`
      );
      w.document.close();
      w.focus();
      w.print();
    } catch {
      toast.error('Não foi possível gerar o QR da máquina.');
    } finally {
      setGerando(false);
    }
  };

  return (
    <button type="button" className="glass-btn secondary" disabled={gerando} onClick={imprimir}>
      {gerando ? 'Gerando...' : 'Imprimir etiqueta QR'}
    </button>
  );
};
