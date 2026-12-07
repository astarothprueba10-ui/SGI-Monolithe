package monolithe.auth_service.repository;

import java.math.BigDecimal;
import java.time.LocalDate;
import java.time.OffsetDateTime;
import java.util.Optional;
import lombok.RequiredArgsConstructor;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Repository;

@Repository
@RequiredArgsConstructor
public class PortalPaymentMailRepository {
    private final JdbcClient jdbc;
    public record Aviso(long id,int intento,String evento,String destinatario,String nombre,String referencia,String codigoPago,
        String proyecto,String lote,String concepto,BigDecimal monto,String moneda,LocalDate fechaOperacion,OffsetDateTime fechaEvento,String motivo) {}
    public Optional<Aviso> reservar() {
        return jdbc.sql("SELECT * FROM sgi_finanzas_privado.sp_reservar_correo_pago_v1()")
            .query((r,i)->new Aviso(r.getLong("id_aviso"),r.getInt("intento"),r.getString("evento"),r.getString("destinatario"),
                r.getString("nombre"),r.getString("referencia"),r.getString("codigo_pago"),r.getString("proyecto"),
                r.getString("lote"),r.getString("concepto"),r.getBigDecimal("monto"),r.getString("moneda"),
                r.getObject("fecha_operacion",LocalDate.class),r.getObject("fecha_evento",OffsetDateTime.class),r.getString("motivo"))).optional();
    }
    public boolean finalizar(Aviso a,String resultado) {
        return Boolean.TRUE.equals(jdbc.sql("SELECT sgi_finanzas_privado.sp_finalizar_correo_pago_v1(:aviso,:intento,:resultado)")
            .param("aviso",a.id()).param("intento",a.intento()).param("resultado",resultado).query(Boolean.class).single());
    }
}
