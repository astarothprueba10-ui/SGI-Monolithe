package monolithe.core_service.service.financiamiento;

import java.math.BigDecimal;
import java.time.LocalDate;
import java.util.ArrayList;
import java.util.List;
import monolithe.core_service.dto.PortalSimularPrepagoRequest;
import org.springframework.dao.DataAccessException;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;
import tools.jackson.core.JacksonException;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

@Service
public class PortalPrepagoService {
    private final JdbcTemplate jdbc;
    private final JsonMapper mapper;
    private final MotorAmortizacionAnticipada motor = new MotorAmortizacionAnticipada();

    public PortalPrepagoService(JdbcTemplate jdbc, JsonMapper mapper) {
        this.jdbc = jdbc;
        this.mapper = mapper;
    }

    public record Proyeccion(long idVenta, long idPlan, int version, String moneda,
            LocalDate fechaCorteHipotetica, LocalDate fechaConsulta, boolean vinculante,
            BigDecimal interesFuturoOriginal, BigDecimal ahorroEstimado,
            MotorAmortizacionAnticipada.Resultado resultado, String advertencia) { }

    @Transactional(readOnly = true)
    public Proyeccion simular(long actor, PortalSimularPrepagoRequest req) {
        if (actor <= 0) throw new ResponseStatusException(HttpStatus.UNAUTHORIZED);
        if (req == null || req.idVenta() == null || req.idVenta() <= 0
                || req.abonoCapital() == null || req.modalidad() == null)
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "Datos de simulación inválidos.");
        JsonNode base = obtenerBase(actor, req.idVenta());
        try { return calcular(base, req); }
        catch (IllegalArgumentException ex) {
            throw new ResponseStatusException(HttpStatus.UNPROCESSABLE_ENTITY,
                    "El abono no es compatible con el saldo o la modalidad.", ex);
        }
    }

    private JsonNode obtenerBase(long actor, long venta) {
        try {
            String json = jdbc.queryForObject(
                    "SELECT sgi_finanzas_privado.sp_portal_prepago_base_v1(CAST(? AS bigint),CAST(? AS bigint))::text",
                    String.class, actor, venta);
            if (json == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
            return mapper.readTree(json);
        } catch (DataAccessException ex) {
            throw traducir(ex);
        } catch (JacksonException ex) {
            throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE, "Base financiera inválida.", ex);
        }
    }

    Proyeccion calcular(JsonNode base, PortalSimularPrepagoRequest req) {
        BigDecimal original = numero(base, "interesFuturoOriginal");
        var tasa = new MotorAmortizacionAnticipada.Tasa(numero(base, "tasaNominalAnualPct"), new BigDecimal("1200"));
        var solicitud = new MotorAmortizacionAnticipada.Solicitud(numero(base, "capitalPendiente"),
                req.abonoCapital(), tasa, numero(base, "cuotaReferencia"), fechas(base), req.modalidad());
        var resultado = motor.simular(solicitud);
        BigDecimal ahorro = original.subtract(resultado.interesesFuturos());
        if (ahorro.signum() < 0) throw new IllegalArgumentException("Interés recalculado excede la base");
        return new Proyeccion(base.path("idVenta").asLong(), base.path("idPlan").asLong(),
                base.path("version").asInt(), base.path("moneda").asText(),
                LocalDate.parse(base.path("fechaCorteHipotetica").asText()),
                LocalDate.parse(base.path("fechaConsulta").asText()), false, original, ahorro, resultado,
                "Proyección hipotética al inicio del período pendiente. No es liquidación a la fecha de hoy; "
                + "no incluye devengo entre vencimientos, mora ni otros conceptos. No registra pagos.");
    }

    private static BigDecimal numero(JsonNode base, String campo) {
        JsonNode nodo = base.path(campo);
        if (!nodo.isNumber()) throw new IllegalArgumentException("Base financiera incompleta");
        return nodo.decimalValue();
    }

    private static List<LocalDate> fechas(JsonNode base) {
        List<LocalDate> fechas = new ArrayList<>();
        if (!base.path("vencimientos").isArray()) throw new IllegalArgumentException("Vencimientos inválidos");
        for (JsonNode nodo : base.path("vencimientos")) fechas.add(LocalDate.parse(nodo.asText()));
        return List.copyOf(fechas);
    }

    private static ResponseStatusException traducir(DataAccessException ex) {
        String msg = String.valueOf(ex.getMostSpecificCause().getMessage());
        if (msg.contains("PORTAL_ACCESO_DENEGADO|") || msg.contains("PORTAL_VENTA_NO_AUTORIZADA|"))
            return new ResponseStatusException(HttpStatus.FORBIDDEN, "Operación no autorizada.", ex);
        if (msg.contains("PREPAGO_CONCILIACION|") || msg.contains("PREPAGO_NO_ELEGIBLE|"))
            return new ResponseStatusException(HttpStatus.CONFLICT,
                    "La simulación automática requiere un financiamiento conciliado. Consulte con Finanzas.", ex);
        return new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE, "No fue posible consultar el financiamiento.", ex);
    }
}
