/** Cabeçalho numerado de seção dos formulários; vira ✓ quando a seção está completa. */
export const SectionBadge = ({
  step,
  label,
  complete,
}: {
  step: string;
  label: string;
  complete: boolean;
}) => (
  <div className="tauze-section-header">
    <div
      className="tauze-section-badge"
      style={
        complete
          ? { background: 'rgba(16,185,129,0.15)', color: '#10b981', transition: 'all 0.3s' }
          : { transition: 'all 0.3s' }
      }
    >
      {complete ? '✓' : step}
    </div>
    <h4 className="tauze-section-title">{label}</h4>
  </div>
);
