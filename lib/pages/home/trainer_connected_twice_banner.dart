import 'package:bike_control/bluetooth/devices/proxy/trainer_connected_twice.dart';
import 'package:bike_control/pages/home/chain_state.dart';
import 'package:bike_control/widgets/home/ampel.dart';
import 'package:bike_control/widgets/ui/colors.dart';
import 'package:bike_control/widgets/ui/type_scale.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

/// Home banner while the trainer app is connected to the trainer directly
/// instead of to BikeControl ([trainerConnectedTwiceNotice]). Not
/// dismissible and never times out: shifting stays broken until the rider
/// re-pairs, so the warning stays until they have. Renders nothing otherwise.
class TrainerConnectedTwiceBanner extends StatelessWidget {
  const TrainerConnectedTwiceBanner({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<TrainerConnectedTwice?>(
      valueListenable: trainerConnectedTwiceNotice,
      builder: (context, notice, _) {
        if (notice == null) return const SizedBox.shrink();

        final theme = Theme.of(context);
        final warning = AmpelStyle.of(context, LinkStatus.attention);

        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Container(
            decoration: ShapeDecoration(
              color: theme.colorScheme.card,
              shadows: bkCardShadow(context),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: warning.color, width: 1.5),
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.all(13),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(color: warning.wash, borderRadius: BorderRadius.circular(11)),
                    child: Icon(LucideIcons.cable, size: 19, color: warning.text),
                  ),
                  const Gap(12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          trainerConnectedTwiceTitle,
                          style: context.typography.base.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const Gap(2),
                        Text(
                          trainerConnectedTwiceBody(notice),
                          style: context.typography.xSmall.copyWith(
                            fontWeight: FontWeight.w500,
                            color: theme.colorScheme.mutedForeground,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
