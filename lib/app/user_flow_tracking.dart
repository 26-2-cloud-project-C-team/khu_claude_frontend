import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import '../core/analytics/event_tracker.dart';
import '../features/directions/models/directions_stage.dart';
import '../features/directions/viewmodels/directions_view_model.dart';
import '../features/search/models/condition_alternative.dart';
import '../features/search/models/origin.dart';
import '../features/search/models/search_condition.dart';
import '../features/search/models/search_result.dart';
import '../features/search/viewmodels/candidate_view_model.dart';
import '../features/search/viewmodels/search_flow_view_model.dart';
import 'router.dart';

/// 사용자 화면의 이용 흐름 이벤트. 화면과 ViewModel은 이벤트를 모르고, 라우트를 조립하는 쪽에서 관찰해 남긴다.

Map<String, Object?> searchCompletedProperties(SearchResult result) {
  final condition = result.condition;
  return {
    'purpose': condition.purpose?.name,
    'origin_type': originType(condition.origin),
    'headcount': condition.headcount,
    'requirements': [for (final r in condition.requirements) r.name],
    'sort_keys': [for (final k in condition.sortKeys) k.name],
    'result_count': result.count,
  };
}

String originType(Origin? origin) => switch (origin) {
  CurrentLocationOrigin() => 'current_location',
  BuildingOrigin() => 'building',
  null => 'none',
};

String alternativeType(ConditionAlternative alternative) => switch (alternative) {
  RemoveRequirement() => 'remove_requirement',
  DecreaseHeadcount() => 'decrease_headcount',
  ClearRequirements() => 'clear_requirements',
};

/// 검색 조건 화면(US-01~03)은 한 경로 안에서 단계를 넘기므로 단계와 위치 조회 시작·결과를 따로 남긴다.
///
/// 출발 건물 선택(US-03)처럼 검색 화면 위에 다른 화면이 열린 동안에도 단계가 바뀐다. 그 단계는 검색 화면으로
/// 돌아왔을 때 남겨, 이벤트 경로가 사용자가 실제로 단계를 본 화면과 같게 한다.
class SearchStepTracking extends StatefulWidget {
  const SearchStepTracking({
    super.key,
    required this.tracker,
    required this.flow,
    required this.child,
  });

  final EventTracker? tracker;
  final SearchFlowViewModel flow;
  final Widget child;

  @override
  State<SearchStepTracking> createState() => _SearchStepTrackingState();
}

class _SearchStepTrackingState extends State<SearchStepTracking> {
  late OriginStatus _originStatus;
  Stopwatch? _locating;
  SearchStep? _reportedStep;
  GoRouter? _router;

  @override
  void initState() {
    super.initState();
    _originStatus = widget.flow.originStatus;
    widget.flow.addListener(_onFlowChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final router = GoRouter.of(context);
    if (router != _router) {
      _router?.routerDelegate.removeListener(_reportStep);
      _router = router..routerDelegate.addListener(_reportStep);
    }
    _reportStep();
  }

  @override
  void dispose() {
    widget.flow.removeListener(_onFlowChanged);
    _router?.routerDelegate.removeListener(_reportStep);
    super.dispose();
  }

  void _onFlowChanged() {
    final status = widget.flow.originStatus;
    if (status != _originStatus) {
      _originStatus = status;
      switch (status) {
        case OriginStatus.locating:
          // 권한 팝업이나 조회 중 표시를 보다가 결과 전에 떠난 세션은 결과 이벤트가 없으므로 시작도 남긴다.
          _locating = Stopwatch()..start();
          widget.tracker?.track('location_request_started');
        case OriginStatus.located || OriginStatus.unavailable:
          widget.tracker?.track(
            'location_requested',
            properties: {
              'result': status.name,
              if (widget.flow.locationFailure case final failure?) 'reason': failure.name,
              if (_locating case final watch?) 'duration_ms': watch.elapsedMilliseconds,
            },
          );
          _locating = null;
        case OriginStatus.idle:
          _locating = null;
      }
    }
    _reportStep();
  }

  void _reportStep() {
    final step = widget.flow.step;
    if (step == _reportedStep || _router?.state.fullPath != AppRoutes.search) return;
    _reportedStep = step;
    widget.tracker?.track(
      'search_step_viewed',
      properties: {'step': step.name, 'entry': widget.flow.isEditing ? 'sheet' : 'funnel'},
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 후보를 넘겨도 경로가 바뀌지 않으므로 보고 있는 후보가 바뀔 때마다 남긴다.
class CandidateTracking extends StatefulWidget {
  const CandidateTracking({
    super.key,
    required this.tracker,
    required this.viewModel,
    required this.child,
  });

  final EventTracker? tracker;
  final CandidateViewModel viewModel;
  final Widget child;

  @override
  State<CandidateTracking> createState() => _CandidateTrackingState();
}

class _CandidateTrackingState extends State<CandidateTracking> {
  String? _reported;

  @override
  void initState() {
    super.initState();
    _report();
    widget.viewModel.addListener(_report);
  }

  @override
  void dispose() {
    widget.viewModel.removeListener(_report);
    super.dispose();
  }

  void _report() {
    final vm = widget.viewModel;
    final id = vm.current?.spaceId;
    if (id == null || id == _reported) return;
    _reported = id;
    widget.tracker?.track(
      'candidate_viewed',
      properties: {
        'space_id': id,
        'rank': vm.rank,
        'total': vm.total,
        'entry': vm.isRestored ? 'restore' : 'search',
      },
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 길찾기 진입, 단계 전환, 화면이 보이는 동안의 heartbeat를 남긴다.
///
/// 모바일 브라우저는 화면이 꺼지면 타이머를 멈추므로 heartbeat는 화면을 켜 둔 시간만 나타낸다.
/// 이동에 걸린 시간은 단계 전환 이벤트 사이의 시각 차이로 계산한다.
class DirectionsTracking extends StatefulWidget {
  const DirectionsTracking({
    super.key,
    required this.tracker,
    required this.viewModel,
    required this.originType,
    this.heartbeatInterval = const Duration(minutes: 1),
    required this.child,
  });

  final EventTracker? tracker;
  final DirectionsViewModel viewModel;
  final String originType;
  final Duration heartbeatInterval;
  final Widget child;

  @override
  State<DirectionsTracking> createState() => _DirectionsTrackingState();
}

class _DirectionsTrackingState extends State<DirectionsTracking> {
  late DirectionsStage _stage;
  Timer? _heartbeat;

  String get _spaceId => widget.viewModel.destination.spaceId;

  @override
  void initState() {
    super.initState();
    _stage = widget.viewModel.stage;
    final tracker = widget.tracker;
    if (tracker == null) return;
    tracker.track(
      'directions_started',
      properties: {'space_id': _spaceId, 'origin_type': widget.originType},
    );
    widget.viewModel.addListener(_onChanged);
    _heartbeat = Timer.periodic(widget.heartbeatInterval, (_) {
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      if (lifecycle == AppLifecycleState.hidden || lifecycle == AppLifecycleState.paused) return;
      tracker.track(
        'directions_heartbeat',
        properties: {'space_id': _spaceId, 'stage': _stage.name},
      );
    });
  }

  @override
  void dispose() {
    _heartbeat?.cancel();
    widget.viewModel.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    final stage = widget.viewModel.stage;
    if (stage == _stage) return;
    widget.tracker?.track(
      'directions_stage_changed',
      properties: {'space_id': _spaceId, 'from': _stage.name, 'to': stage.name},
    );
    _stage = stage;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
