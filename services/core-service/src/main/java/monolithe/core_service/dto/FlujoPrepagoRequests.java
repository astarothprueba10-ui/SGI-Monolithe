package monolithe.core_service.dto;

import jakarta.validation.constraints.*;
import java.math.BigDecimal;
import java.time.LocalDate;
import java.util.UUID;

public final class FlujoPrepagoRequests {
 private FlujoPrepagoRequests() { }
 public enum Modalidad { REDUCIR_PLAZO, REDUCIR_CUOTA, LIQUIDACION_TOTAL }
 public enum Decision { APROBAR, OBSERVAR, RECHAZAR }
 public record Cotizar(@NotNull UUID idSolicitud,@NotNull @Positive Long idVenta,@NotNull @Positive Long idPlan,
     @NotNull Modalidad modalidad,@Min(1) @Max(36) Integer cantidad,@NotNull @Positive @Digits(integer=12,fraction=2) BigDecimal monto,
     @NotNull LocalDate fechaCorte) { }
 public record Conformar(@NotNull UUID idSolicitud,@NotNull @Positive @Digits(integer=12,fraction=2) BigDecimal monto) { }
 public record Cancelar(@NotNull UUID idSolicitud) { }
 public record Preparar(@NotNull UUID idSolicitud,@NotNull UUID idCarga,@NotNull @Positive Integer idMetodoPago,@NotNull @Positive Long idCuenta,
     @NotNull LocalDate fechaOperacion,@NotBlank @Size(max=100) String numeroOperacion,
     @NotNull @Positive @Digits(integer=12,fraction=2) BigDecimal monto,@NotBlank @Size(max=180) String nombreArchivo,
     @NotBlank @Size(max=80) String tipoMime,@NotNull @Min(1) @Max(5242880) Long tamanioBytes) { }
 public record Registrar(@NotNull UUID idCarga) { }
 public record Revisar(@NotNull UUID idCarga,@NotNull Decision decision,@Size(max=500) String mensaje,
     @Positive Long idCuenta,LocalDate fechaOperacion,@Size(max=100) String numeroOperacion,
     @Positive @Digits(integer=12,fraction=2) BigDecimal monto) { }
}
