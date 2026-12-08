package monolithe.core_service.dto;

import jakarta.validation.constraints.Digits;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Positive;
import java.math.BigDecimal;
import java.util.UUID;
import monolithe.core_service.service.financiamiento.MotorAmortizacionAnticipada.Modalidad;

public record PortalSolicitarAtencionPrepagoRequest(
        @NotNull UUID idSolicitud, @NotNull @Positive Long idVenta,
        @NotNull Modalidad modalidad,
        @Positive @Digits(integer=12, fraction=2) BigDecimal montoReferencial) { }
