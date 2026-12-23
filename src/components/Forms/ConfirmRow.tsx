/** Linha "rótulo: valor" dos modais de confirmação de movimentação. */
export function Row({ label, value, color }: { label: string; value: string; color?: string }) {
  return (
    <div
      style={{
        display: 'flex',
        justifyContent: 'space-between',
        alignItems: 'center',
        gap: '12px',
      }}
    >
      <span style={{ fontSize: '12px', fontWeight: 600, color: 'hsl(var(--text-muted))' }}>
        {label}
      </span>
      <span
        style={{
          fontSize: '12px',
          fontWeight: 800,
          color: color || 'hsl(var(--text-main))',
          textAlign: 'right',
        }}
      >
        {value}
      </span>
    </div>
  );
}
