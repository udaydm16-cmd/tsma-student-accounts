import 'package:material_ui/material_ui.dart';

import 'belts.dart';

const forest = Color(0xff12453c);
const paper = Color(0xfff5f7f4);
const gold = Color(0xffe9c77b);

class TsmaLogo extends StatelessWidget {
  const TsmaLogo({super.key, this.size = 40});
  final double size;

  @override
  Widget build(BuildContext context) => ClipOval(
    child: Image.asset(
      'assets/brand/logo.png',
      height: size,
      width: size,
      fit: BoxFit.cover,
      semanticLabel: 'The School of Martial Arts logo',
    ),
  );
}

class TsmaBanner extends StatelessWidget {
  const TsmaBanner({
    super.key,
    required this.title,
    required this.image,
    this.subtitle,
  });
  final String title;
  final String image;
  final String? subtitle;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0.0, end: 1.0),
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 420),
    curve: Curves.easeOutCubic,
    builder: (_, progress, child) => Opacity(
      opacity: progress,
      child: Transform.translate(
        offset: Offset(0, 12 * (1 - progress)),
        child: child,
      ),
    ),
    child: DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        boxShadow: const [
          BoxShadow(
            color: Color(0x3b12453c),
            blurRadius: 20,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 172),
          child: Stack(
            fit: StackFit.passthrough,
            children: [
              Positioned.fill(
                child: Image.asset(
                  image,
                  fit: BoxFit.cover,
                  alignment: const Alignment(0, -0.34),
                  excludeFromSemantics: true,
                ),
              ),
              const Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0x2609211b), Color(0xe909211b)],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 76, 18, 18),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    const TsmaLogo(size: 48),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            title,
                            style: Theme.of(context).textTheme.titleLarge
                                ?.copyWith(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w800,
                                ),
                          ),
                          if (subtitle != null)
                            Text(
                              subtitle!,
                              style: const TextStyle(color: gold),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class BeltTag extends StatelessWidget {
  const BeltTag(this.belt, {super.key});
  final Belt? belt;

  @override
  Widget build(BuildContext context) => Chip(
    avatar: Container(
      width: 14,
      height: 14,
      decoration: BoxDecoration(
        color: Color(belt?.color ?? 0xffb4b7ae),
        shape: BoxShape.circle,
        border: Border.all(color: const Color(0xff727a72)),
      ),
    ),
    label: Text(belt == null ? 'Belt unassigned' : '${belt!.label} belt'),
  );
}
