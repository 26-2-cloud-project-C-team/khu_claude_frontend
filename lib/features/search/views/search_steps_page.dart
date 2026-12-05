import 'package:flutter/material.dart';

import '../../../core/location/location_repository.dart';
import '../../../core/models/purpose.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_chip.dart';
import '../../../core/widgets/app_option_row.dart';
import '../../../core/widgets/app_selection_mode.dart';
import '../../../core/widgets/app_step_scaffold.dart';
import '../../../core/widgets/app_stepper.dart';
import '../models/origin.dart';
import '../models/requirement.dart';
import '../models/search_condition.dart';
import '../models/search_result.dart';
import '../models/sort_key.dart';
import '../viewmodels/search_flow_view_model.dart';

/// US-01 · US-02 검색 조건 5단계. 단계는 한 페이지 안에서 좌→우 슬라이드로 바뀐다.
class SearchStepsPage extends StatefulWidget {
  const SearchStepsPage({
    super.key,
    required this.viewModel,
    required this.onExit,
    required this.onChooseBuilding,
    required this.onSearched,
  });

  final SearchFlowViewModel viewModel;

  /// 첫 단계, 또는 조건 시트에서 들어온 단계에서 뒤로 갔을 때.
  final VoidCallback onExit;

  /// US-03으로. [locationUnavailable]이면 위치를 못 가져와서 바로 넘어가는 경우다.
  final void Function({required bool locationUnavailable}) onChooseBuilding;

  /// 검색 완료. 결과가 비었으면 US-05, 아니면 US-04로 보낸다.
  final ValueChanged<SearchResult> onSearched;

  @override
  State<SearchStepsPage> createState() => _SearchStepsPageState();
}

class _SearchStepsPageState extends State<SearchStepsPage> {
  SearchFlowViewModel get _vm => widget.viewModel;

  Future<void> _locate() async {
    await _vm.locate();
    // 조회를 기다리는 사이 '다른 건물에서 출발할래요'로 US-03을 이미 열었으면 또 열지 않는다.
    if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
    if (_vm.originStatus == OriginStatus.unavailable && _vm.condition.origin == null) {
      widget.onChooseBuilding(locationUnavailable: true);
    }
  }

  void _back() {
    if (!_vm.back()) widget.onExit();
  }

  Future<void> _search() async {
    final result = await _vm.search();
    if (!mounted) return;
    // 실패하면 버튼만 다시 켠다. 통신 오류 재시도 안내는 설계(DS-00 ②)에서 뺐다.
    if (result == null) return;
    widget.onSearched(result);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _vm,
      builder: (context, _) {
        final step = _vm.step;
        final canProceed = _vm.canProceed && !_vm.isSearching;
        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) _back();
          },
          child: AppStepScaffold(
            step: step.index,
            filledSteps: SearchStep.values.where(_vm.isStepFilled).length,
            totalSteps: SearchStep.values.length,
            title: _title(step),
            subtitle: _subtitle(step),
            onBack: _back,
            ctaLabel: step == SearchStep.origin && _vm.condition.origin == null ? '다음' : _ctaLabel(step),
            onCta: !canProceed
                ? null
                : step == SearchStep.sort
                ? _search
                : _vm.next,
            body: _body(step),
          ),
        );
      },
    );
  }

  String _title(SearchStep step) => switch (step) {
    SearchStep.origin => '어디서 출발할까요?',
    SearchStep.purpose => '어떤 공간을 찾아 드릴까요?',
    SearchStep.headcount => '몇 명이 이용하나요?',
    SearchStep.requirements => '필요한 조건이 있으면 선택해주세요',
    SearchStep.sort => '어떤 공간부터 보여 드릴까요?',
  };

  String _subtitle(SearchStep step) => switch (step) {
    SearchStep.origin => '가까운 공간부터 보여 드려요',
    SearchStep.purpose => '이용 목적에 해당하는 공간을 하나만 선택해주세요',
    SearchStep.headcount => '함께 사용하는 인원을 알려주세요',
    SearchStep.requirements || SearchStep.sort => '여러 개 고를 수 있어요',
  };

  String _ctaLabel(SearchStep step) => switch (step) {
    SearchStep.origin => '이 위치에서 시작',
    SearchStep.sort => '공간 찾기',
    _ => '다음',
  };

  Widget _body(SearchStep step) => switch (step) {
    SearchStep.origin => _OriginBody(
      viewModel: _vm,
      onCurrentLocation: _locate,
      onOtherBuilding: () => widget.onChooseBuilding(locationUnavailable: false),
    ),
    SearchStep.purpose => Column(
      spacing: AppSpacing.between,
      children: [
        for (final p in Purpose.values)
          AppOptionRow(
            title: p.label,
            selected: _vm.condition.purpose == p,
            onTap: () => _vm.selectPurpose(p),
          ),
      ],
    ),
    SearchStep.headcount => Center(
      child: AppStepper(
        value: _vm.condition.headcount,
        min: SearchCondition.minHeadcount,
        max: SearchCondition.maxHeadcount,
        unit: '명',
        onChanged: _vm.setHeadcount,
      ),
    ),
    SearchStep.requirements => _RequirementsBody(viewModel: _vm),
    SearchStep.sort => Column(
      spacing: AppSpacing.between,
      children: [
        for (final k in SortKey.values)
          AppOptionRow(
            title: k.label,
            subtitle: k.description,
            selected: _vm.condition.sortKeys.contains(k),
            onTap: () => _vm.toggleSortKey(k),
            mode: AppSelectionMode.multiple,
          ),
      ],
    ),
  };
}

/// 출발점을 고르기 전에는 현재 위치와 건물 선택을 같은 비중으로 보여준다.
/// 위치 권한 팝업은 '현재 위치'를 눌렀을 때만 뜬다.
class _OriginBody extends StatelessWidget {
  const _OriginBody({required this.viewModel, required this.onCurrentLocation, required this.onOtherBuilding});

  final SearchFlowViewModel viewModel;
  final VoidCallback onCurrentLocation;
  final VoidCallback onOtherBuilding;

  /// 평소에는 이름만 보여주고, 조회 중이거나 실패했을 때만 한 줄 안내를 붙인다.
  String? get _currentLocationCaption => switch ((viewModel.originStatus, viewModel.locationFailure)) {
    (OriginStatus.locating, _) => '위치를 찾는 중',
    (OriginStatus.unavailable, LocationFailure.permissionDenied) => '브라우저에서 위치 권한을 허용해주세요',
    (OriginStatus.unavailable, _) => '위치를 찾지 못했어요 · 다시 시도',
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final origin = viewModel.condition.origin;
    if (origin == null) {
      final locating = viewModel.originStatus == OriginStatus.locating;
      return Column(
        spacing: AppSpacing.between,
        children: [
          _OriginChoice(
            // 현재 위치는 경희블루 전용이다(DS-00).
            icon: Icons.my_location,
            iconColor: AppColors.khuBlue,
            label: '현재 위치',
            caption: _currentLocationCaption,
            busy: locating,
            onTap: locating ? null : onCurrentLocation,
          ),
          _OriginChoice(
            icon: Icons.apartment_outlined,
            iconColor: AppColors.gray700,
            label: '건물 선택',
            onTap: onOtherBuilding,
          ),
        ],
      );
    }
    final (title, detail) = switch (origin) {
      CurrentLocationOrigin(:final fix, :final nearestBuilding) => (
        '현재 위치',
        '${nearestBuilding == null ? '현재 위치' : '${nearestBuilding.name} 앞'} · 정확도 ±${fix.accuracyMeters.round()}m',
      ),
      BuildingOrigin(:final building) => ('출발 건물', building.name),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppCard(
          child: Row(
            children: [
              // 현재 위치는 경희블루 전용이다(DS-00).
              const Icon(Icons.my_location, color: AppColors.khuBlue),
              const SizedBox(width: AppSpacing.between),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: AppTypography.h3),
                    const SizedBox(height: AppSpacing.textLine),
                    Text(detail, style: AppTypography.body2.copyWith(color: AppColors.gray700)),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.between),
        AppButton(
          label: '다른 건물에서 출발할래요',
          onPressed: onOtherBuilding,
          variant: AppButtonVariant.text,
        ),
      ],
    );
  }
}

/// 출발점 선택지. 시작 화면의 목적 타일과 같은 모양(아이콘 · 이름 · 화살표)으로 맞춘다.
class _OriginChoice extends StatelessWidget {
  const _OriginChoice({
    required this.icon,
    required this.iconColor,
    required this.label,
    this.caption,
    this.busy = false,
    required this.onTap,
  });

  final IconData icon;
  final Color iconColor;
  final String label;
  final String? caption;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final caption = this.caption;
    return Material(
      color: AppColors.gray50,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.option),
        side: const BorderSide(color: AppColors.gray100, width: 1.5),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        splashFactory: NoSplash.splashFactory,
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 60),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            child: Row(
              children: [
                Icon(icon, size: 24, color: iconColor),
                const SizedBox(width: AppSpacing.between),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label, style: AppTypography.body1.copyWith(color: AppColors.gray900)),
                      if (caption != null) ...[
                        const SizedBox(height: 2),
                        Text(caption, style: AppTypography.caption.copyWith(color: AppColors.gray600)),
                      ],
                    ],
                  ),
                ),
                if (busy)
                  const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.khuBlue),
                  )
                else
                  const Icon(Icons.chevron_right, size: 20, color: AppColors.gray400),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RequirementsBody extends StatelessWidget {
  const _RequirementsBody({required this.viewModel});

  final SearchFlowViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    final selected = viewModel.condition.requirements;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: AppSpacing.inside,
          runSpacing: AppSpacing.inside,
          children: [
            for (final r in Requirement.values)
              AppChip(
                label: r.label,
                selected: selected.contains(r),
                onTap: () => viewModel.toggleRequirement(r),
                mode: AppSelectionMode.multiple,
              ),
          ],
        ),
        if (selected.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.between),
          Text(
            '${selected.length}개 선택됨 · 고른 조건을 모두 만족하는 공간만 보여드려요',
            style: AppTypography.caption.copyWith(color: AppColors.gray500),
          ),
        ],
      ],
    );
  }
}
