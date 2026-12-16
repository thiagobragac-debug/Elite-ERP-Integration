import { fmtSalvoEm } from '../../lib/offlineCache';

/**
 * Aviso do Modo Campo (UX-03): a tela abriu com a cópia guardada neste aparelho porque
 * o servidor não respondeu. Mostra de quando são os dados.
 */
export function AvisoDadosSalvos({
  salvoEm,
  detalhe,
}: {
  salvoEm: string | null;
  detalhe: string;
}) {
  if (!salvoEm) {
    return null;
  }
  return (
    <div
      role="status"
      style={{
        margin: '8px 0',
        padding: '8px 12px',
        borderRadius: 8,
        fontSize: 12,
        background: 'rgba(245, 158, 11, 0.15)',
        border: '1px solid rgba(245, 158, 11, 0.5)',
        color: '#fbbf24',
      }}
    >
      📵 Sem conexão: usando dados salvos neste aparelho em {fmtSalvoEm(salvoEm)}. {detalhe}
    </div>
  );
}
