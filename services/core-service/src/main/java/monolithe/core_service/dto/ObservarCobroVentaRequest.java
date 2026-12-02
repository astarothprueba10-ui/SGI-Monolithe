package monolithe.core_service.dto;
import jakarta.validation.constraints.*;
public record ObservarCobroVentaRequest(Long idComprobante,Long idDesglose,
 @NotBlank @Size(min=10,max=500) String motivo,java.util.UUID idCarga) {}
