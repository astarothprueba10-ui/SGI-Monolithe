package monolithe.core_service.dto;

import jakarta.validation.constraints.Digits;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Positive;
import java.math.BigDecimal;
import monolithe.core_service.service.financiamiento.MotorAmortizacionAnticipada.Modalidad;

public record PortalProyeccionPrepagoRequest(@NotNull @Positive Long idVenta,
        @NotNull Modalidad modalidad, @Positive @Digits(integer=12, fraction=2) BigDecimal abonoCapital) { }
