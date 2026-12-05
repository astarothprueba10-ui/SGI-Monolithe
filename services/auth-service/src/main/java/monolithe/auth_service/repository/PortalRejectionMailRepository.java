package monolithe.auth_service.repository;

import java.math.BigDecimal;
import java.time.LocalDate;
import java.util.Optional;
import lombok.RequiredArgsConstructor;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Repository;

@Repository
@RequiredArgsConstructor
public class PortalRejectionMailRepository {
    private final JdbcClient jdbc;
    public record Aviso(long voucher,int intento,String destinatario,String nombre,String codigoVenta,
        String proyecto,String lote,String concepto,BigDecimal monto,String moneda,LocalDate fechaOperacion,String motivo,String ruta) {}
    public Optional<Aviso> reservar() {
        return jdbc.sql("SELECT * FROM sgi_finanzas_privado.sp_reservar_correo_rechazo_v1()")
            .query((r,i)->new Aviso(r.getLong("id_voucher"),r.getInt("intento"),r.getString("destinatario"),
                r.getString("nombre"),r.getString("codigo_venta"),r.getString("proyecto"),r.getString("lote"),
                r.getString("concepto"),r.getBigDecimal("monto"),r.getString("moneda"),r.getObject("fecha_operacion",LocalDate.class),
                r.getString("motivo"),r.getString("ruta"))).optional();
    }
    public boolean finalizar(Aviso aviso,String resultado) {
        return Boolean.TRUE.equals(jdbc.sql("SELECT sgi_finanzas_privado.sp_finalizar_correo_rechazo_v1(:voucher,:intento,:resultado)")
            .param("voucher",aviso.voucher()).param("intento",aviso.intento()).param("resultado",resultado).query(Boolean.class).single());
    }
}
